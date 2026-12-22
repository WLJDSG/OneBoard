//! Open-Meteo local civil dates are intentionally kept as strings, including on DST changes.
mod holidays;
mod index;
mod places;
use serde_json::{json, Value};
use std::ffi::{c_char, CString};

fn condition(code: &Value) -> &'static str {
    match code.as_i64() {
        Some(0) => "clear",
        Some(1 | 2) => "partly",
        Some(3) => "cloud",
        Some(45 | 48) => "fog",
        Some(51..=55) => "drizzle",
        Some(56 | 57 | 66 | 67) => "ice",
        Some(61..=65 | 80..=82) => "rain",
        Some(71..=77 | 85 | 86) => "snow",
        Some(95..=99) => "storm",
        _ => "unknown",
    }
}
fn rounded(v: &Value) -> Option<i32> {
    v.as_f64()
        .filter(|n| n.abs() < 10000.)
        .map(|n| n.round() as i32)
}
fn clock(v: &Value) -> Option<&str> {
    let (_, time) = v.as_str()?.split_once('T')?;
    let (h, m) = time.split_once(':')?;
    (h.parse::<u8>().ok()? < 24 && m.parse::<u8>().ok()? < 60).then_some(time)
}
fn cities(v: &Value) -> Option<Value> {
    if v.get("generationtime_ms").is_none() && v.get("results").is_none() {
        return None;
    }
    let results:Vec<_>=v["results"].as_array().into_iter().flatten().take(8).filter_map(|c|{
        let lat=c["latitude"].as_f64()?;
        let lon=c["longitude"].as_f64()?;
        if lat.abs()>90. || lon.abs()>180. {return None}
        Some(json!({"name":c["name"].as_str()?,"region":c["admin1"].as_str(),"country":c["country"].as_str(),
            "latitude":lat,"longitude":lon,"zone":c["timezone"].as_str()?}))
    }).collect();
    Some(json!(results))
}
fn forecast(v: &Value) -> Option<Value> {
    let d = &v["daily"];
    let h = &v["hourly"];
    let dates = d["time"].as_array()?;
    if dates.len() != 7 || !dates.windows(2).all(|w| w[0].as_str() < w[1].as_str()) {
        return None;
    }
    let mut days = Vec::new();
    for (i, date) in dates.iter().enumerate() {
        let key = date.as_str()?;
        if key.len() != 10 {
            return None;
        }
        let high = rounded(&d["temperature_2m_max"][i])?;
        let low = rounded(&d["temperature_2m_min"][i])?;
        if high < low {
            return None;
        }
        let mut hours = Vec::new();
        let mut humidity = Vec::new();
        for (j, t) in h["time"].as_array()?.iter().take(175).enumerate() {
            if t.as_str()?.split_once('T')?.0 != key {
                continue;
            }
            if let Some(rh) = rounded(&h["relative_humidity_2m"][j]) {
                humidity.push(rh)
            }
            if let Some(temp) = rounded(&h["temperature_2m"][j]) {
                hours.push(json!({"time":clock(t)?,"temperature":temp,"rain":rounded(&h["precipitation_probability"][j]),
                    "condition":condition(&h["weather_code"][j]),"night":h["is_day"][j]==0}));
            }
        }
        let wind = d["wind_speed_10m_max"][i].as_f64().map(|speed| {
            [
                0.3, 1.6, 3.4, 5.5, 8.0, 10.8, 13.9, 17.2, 20.8, 24.5, 28.5, 32.7,
            ]
            .partition_point(|&threshold| threshold <= speed)
        });
        let direction = d["wind_direction_10m_dominant"][i]
            .as_f64()
            .map(|deg| ((deg / 45.).round() as i32).rem_euclid(8));
        let mean =
            (!humidity.is_empty()).then(|| humidity.iter().sum::<i32>() / humidity.len() as i32);
        days.push(json!({"date":key,"high":high,"low":low,"condition":condition(&d["weather_code"][i]),
        "rain":rounded(&d["precipitation_probability_max"][i]),"amount":d["precipitation_sum"][i].as_f64(),
        "sunrise":clock(&d["sunrise"][i]),"sunset":clock(&d["sunset"][i]),"uv":rounded(&d["uv_index_max"][i]),
        "wind":wind,"direction":direction,"humidity":mean,"hours":hours}));
    }
    Some(json!(days))
}

/// # Safety
/// Input must reference len readable bytes. Release a non-null result once with ob_weather_free.
#[no_mangle]
pub unsafe extern "C" fn ob_weather_parse(
    data: *const u8,
    len: usize,
    search: bool,
) -> *mut c_char {
    if data.is_null() || len > 262144 {
        return std::ptr::null_mut();
    }
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    serde_json::from_slice::<Value>(bytes)
        .ok()
        .and_then(|v| if search { cities(&v) } else { forecast(&v) })
        .and_then(|v| CString::new(v.to_string()).ok())
        .map_or(std::ptr::null_mut(), CString::into_raw)
}
/// # Safety
/// Pointer must be a live allocation returned by ob_weather_parse.
#[no_mangle]
pub unsafe extern "C" fn ob_weather_free(p: *mut c_char) {
    if !p.is_null() {
        drop(unsafe { CString::from_raw(p) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn local_midnight_missing_and_zero() {
        let mut v = json!({"daily":{"time":["2026-12-31","2027-01-01","2027-01-02","2027-01-03","2027-01-04","2027-01-05","2027-01-06"],
        "temperature_2m_max":[1,2,3,4,5,6,7],"temperature_2m_min":[-3,0,0,0,0,0,0],"wind_speed_10m_max":[3.4],"weather_code":[0,95]},
        "hourly":{"time":["2026-12-31T23:00","2027-01-01T00:00"],"temperature_2m":[-1.6,0],"precipitation_probability":[null,0]}});
        let days = forecast(&v).unwrap();
        assert_eq!(days[0]["hours"][0]["temperature"], -2);
        assert!(days[0]["hours"][0]["rain"].is_null());
        assert_eq!(days[1]["hours"][0]["rain"], 0);
        assert_eq!(days[0]["wind"], 3);
        assert_eq!(days[1]["condition"], "storm");
        assert!(days[1]["humidity"].is_null());
        v["daily"]["temperature_2m_min"][1] = Value::Null;
        assert!(forecast(&v).is_none());
    }
    #[test]
    fn empty_search_and_bad_coordinates() {
        assert_eq!(cities(&json!({"generationtime_ms":1})), Some(json!([])));
        assert_eq!(
            cities(
                &json!({"results":[{"latitude":120,"longitude":35,"name":"x","timezone":"UTC"}]})
            ),
            Some(json!([]))
        );
        assert!(cities(&json!({"error":true})).is_none());
    }
}
