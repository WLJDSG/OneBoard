//! Compact GeoNames index. Lookup stays on device, including the one-shot location fix.
use serde_json::{json, Value};
use std::collections::BTreeSet;
use std::ffi::{c_char, CString};

fn city(row: &[&str], zh: bool) -> Option<Value> {
    if row.len() != 10 {
        return None;
    }
    Some(json!({
        "id":row[3], "country":row[0], "region":row[if zh {2} else {1}],
        "name":row[if zh {5} else {4}],
        "latitude":row[6].parse::<f64>().ok()?, "longitude":row[7].parse::<f64>().ok()?, "zone":row[8]
    }))
}

fn lookup(places: &str, query: &Value) -> Option<Value> {
    let zh = query["zh"] == true;
    match query["action"].as_str()? {
        "regions" => {
            let mut regions = BTreeSet::new();
            for line in places.lines() {
                let mut fields = line.split('\t');
                let code = fields.next()?;
                let label = fields.nth(if zh { 1 } else { 0 })?;
                regions.insert((code, label));
            }
            Some(json!(regions))
        }
        "cities" => {
            let code = query["country"].as_str()?;
            let region = query["region"].as_str()?;
            let mut results = vec![];
            for line in places.lines().filter(|line| line.starts_with(code)) {
                let row: Vec<_> = line.split('\t').collect();
                if row.len() == 10 && row[0] == code && row[if zh { 2 } else { 1 }] == region {
                    results.push(city(&row, zh)?);
                }
            }
            Some(Value::Array(results))
        }
        "search" => {
            let term = query["query"].as_str()?.trim().to_lowercase();
            if term.is_empty() {
                return Some(Value::Array(vec![]));
            }
            let region_filter = query["region"]
                .as_str()
                .map(|r| r.trim().to_lowercase())
                .filter(|r| !r.is_empty());
            let limit = query["limit"].as_u64().unwrap_or(5).clamp(1, 10) as usize;
            let mut scored: Vec<(u8, u64, Value)> = vec![];
            for line in places.lines() {
                let row: Vec<_> = line.split('\t').collect();
                if row.len() != 10 {
                    continue;
                }
                if let Some(ref rf) = region_filter {
                    let r_en = row[1].to_lowercase();
                    let r_zh = row[2].to_lowercase();
                    if !r_en.contains(rf) && !r_zh.contains(rf) {
                        continue;
                    }
                }
                let n_en = row[4].to_lowercase();
                let n_zh = row[5].to_lowercase();
                let rank = if n_zh == term || n_en == term {
                    0
                } else if n_zh.starts_with(&term) || n_en.starts_with(&term) {
                    1
                } else if n_zh.contains(&term) || n_en.contains(&term) {
                    2
                } else {
                    continue;
                };
                let pop = row[9].parse::<u64>().unwrap_or(0);
                if let Some(val) = city(&row, zh) {
                    scored.push((rank, pop, val));
                }
            }
            scored.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| b.1.cmp(&a.1)));
            let results: Vec<Value> = scored.into_iter().take(limit).map(|(_, _, v)| v).collect();
            Some(Value::Array(results))
        }
        "nearest" => {
            let lat = query["latitude"].as_f64()?;
            let lon = query["longitude"].as_f64()?;
            if lat.abs() > 90. || lon.abs() > 180. {
                return None;
            }
            let mut best = None;
            // Don't substitute a distant city when outside catalog coverage.
            let mut distance = (80.0_f64 / 6371.0 / 2.0).sin().powi(2);
            for line in places.lines() {
                let mut fields = line.split('\t');
                let y = fields.nth(6)?.parse::<f64>().ok()?;
                if (y - lat).abs() > 0.73 {
                    continue;
                }
                let x = fields.next()?.parse::<f64>().ok()?;
                let d = ((lat - y).to_radians() / 2.).sin().powi(2)
                    + lat.to_radians().cos()
                        * y.to_radians().cos()
                        * ((lon - x).to_radians() / 2.).sin().powi(2);
                if d < distance {
                    distance = d;
                    best = Some(line)
                }
            }
            city(&best?.split('\t').collect::<Vec<_>>(), zh)
        }
        _ => None,
    }
}

/// # Safety
/// Both buffers must be readable for their supplied lengths. Free a non-null result with ob_weather_free once.
#[no_mangle]
pub unsafe extern "C" fn ob_weather_places(
    data: *const u8,
    len: usize,
    index: *const u8,
    n: usize,
) -> *mut c_char {
    if data.is_null() || len > 4096 || index.is_null() || n > 6_000_000 {
        return std::ptr::null_mut();
    }
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    serde_json::from_slice::<Value>(bytes)
        .ok()
        .and_then(|v| {
            lookup(
                std::str::from_utf8(unsafe { std::slice::from_raw_parts(index, n) }).ok()?,
                &v,
            )
        })
        .and_then(|v| CString::new(v.to_string()).ok())
        .map_or(std::ptr::null_mut(), CString::into_raw)
}

#[cfg(test)]
mod tests {
    use super::*;
    const SAMPLE:&str="CN\tZhejiang\t浙江省\t1\tHangzhou\t杭州\t30.29\t120.16\tAsia/Shanghai\t123\nCN\tZhejiang\t浙江省\t2\tNingbo\t宁波\t29.87\t121.55\tAsia/Shanghai\t100\nUS\tTexas\t得克萨斯\t3\tSpringfield\t斯普林菲尔德\t35.10\t-101.83\tAmerica/Chicago\t50\nUS\tIllinois\t伊利诺伊\t4\tSpringfield\t斯普林菲尔德\t39.78\t-89.65\tAmerica/New_York\t116";

    #[test]
    fn search_ranks_and_disambiguates_same_name_cities() {
        let all = lookup(SAMPLE, &json!({"action":"search","query":"Springfield","zh":false,"limit":5})).unwrap();
        let arr = all.as_array().unwrap();
        assert_eq!(arr.len(), 2);
        assert_eq!(arr[0]["id"], "4"); // higher population first
        assert_eq!(arr[1]["id"], "3");

        let filtered = lookup(SAMPLE, &json!({"action":"search","query":"Springfield","region":"Texas","zh":false,"limit":5})).unwrap();
        assert_eq!(filtered.as_array().unwrap().len(), 1);
        assert_eq!(filtered[0]["region"], "Texas");

        let zh = lookup(SAMPLE, &json!({"action":"search","query":"杭州","zh":true,"limit":1})).unwrap();
        assert_eq!(zh.as_array().unwrap().len(), 1);
        assert_eq!(zh[0]["name"], "杭州");
    }

    #[test]
    fn region_and_local_fix_agree() {
        let data = lookup(
            SAMPLE,
            &json!({"action":"cities","country":"CN","region":"浙江省","zh":true}),
        )
        .unwrap();
        let fix = lookup(
            SAMPLE,
            &json!({"action":"nearest","latitude":30.29,"longitude":120.16,"zh":true}),
        )
        .unwrap();
        assert_eq!(fix["name"], "杭州");
        assert!(data.as_array().unwrap().contains(&fix));
        assert!(data.as_array().unwrap().iter().any(|c| c["name"] == "宁波"));
        assert_eq!(
            lookup(
                SAMPLE,
                &json!({"action":"nearest","latitude":30.29,"longitude":120.16})
            )
            .unwrap()["id"],
            fix["id"]
        );
        assert!(lookup(
            SAMPLE,
            &json!({"action":"nearest","latitude":0.0,"longitude":0.0})
        )
        .is_none());
    }
}
