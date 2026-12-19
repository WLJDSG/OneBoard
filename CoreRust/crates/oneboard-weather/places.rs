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
    const SAMPLE:&str="CN\tZhejiang\t浙江省\t1\tHangzhou\t杭州\t30.29\t120.16\tAsia/Shanghai\t123\nCN\tZhejiang\t浙江省\t2\tNingbo\t宁波\t29.87\t121.55\tAsia/Shanghai\t100";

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
