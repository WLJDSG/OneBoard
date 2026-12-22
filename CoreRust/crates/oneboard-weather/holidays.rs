//! Calendar civil dates are keys, never UTC timestamps. Decode before crossing the plugin boundary.
use serde::{
    de::{Error, MapAccess, Visitor},
    Deserialize, Deserializer,
};
use std::{collections::BTreeMap, fmt};

#[derive(Deserialize, Debug, PartialEq)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Snapshot {
    schema_version: u8,
    calendar: String,
    year: u16,
    revision: u32,
    sources: Vec<String>,
    #[serde(deserialize_with = "unique_days")]
    days: BTreeMap<String, Day>,
}

#[derive(Deserialize, Debug, PartialEq)]
#[serde(deny_unknown_fields)]
struct Day {
    r#type: String,
    name: String,
}

fn unique_days<'de, D: Deserializer<'de>>(d: D) -> Result<BTreeMap<String, Day>, D::Error> {
    struct Days;
    impl<'de> Visitor<'de> for Days {
        type Value = BTreeMap<String, Day>;
        fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
            f.write_str("unique dates")
        }
        fn visit_map<M: MapAccess<'de>>(self, mut map: M) -> Result<Self::Value, M::Error> {
            let mut days = BTreeMap::new();
            while let Some((date, day)) = map.next_entry()? {
                if days.insert(date, day).is_some() {
                    return Err(M::Error::custom("duplicate date"));
                }
            }
            Ok(days)
        }
    }
    d.deserialize_map(Days)
}

fn valid_date(key: &str, year: u16) -> bool {
    let bytes = key.as_bytes();
    if bytes.len() != 10
        || !key.is_ascii()
        || !key.starts_with(&format!("{year}-"))
        || bytes[7] != b'-'
    {
        return false;
    }
    let (Ok(month), Ok(day)) = (key[5..7].parse::<u8>(), key[8..].parse::<u8>()) else {
        return false;
    };
    let leap = year.is_multiple_of(4) && (!year.is_multiple_of(100) || year.is_multiple_of(400));
    let end = match month {
        2 if leap => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        _ => return false,
    };
    (1..=end).contains(&day) && key == format!("{year}-{month:02}-{day:02}")
}

fn official(link: &str) -> bool {
    let Some((host, path)) = link
        .strip_prefix("https://")
        .and_then(|s| s.split_once('/'))
    else {
        return false;
    };
    !path.is_empty()
        && link.len() <= 1024
        && link.bytes().all(|c| c.is_ascii_graphic() && c != b'\\')
        && host.ends_with(".gov.cn")
        && host
            .split('.')
            .all(|s| !s.is_empty() && s.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-'))
}

fn parse(data: &[u8], year: u16) -> Option<Snapshot> {
    if data.len() > 65536 || !(1901..=2100).contains(&year) {
        return None;
    }
    let s: Snapshot = serde_json::from_slice(data).ok()?;
    (s.schema_version == 1
        && s.calendar == "CN"
        && s.year == year
        && s.revision > 0
        && (1..=16).contains(&s.sources.len())
        && s.sources.iter().all(|url| official(url))
        && !s.days.is_empty()
        && s.days.iter().all(|(key, day)| {
            valid_date(key, year)
                && matches!(day.r#type.as_str(), "dayOff" | "makeupWorkday")
                && !day.name.trim().is_empty()
                && day.name.chars().count() <= 24
                && !day.name.contains(char::is_control)
        }))
    .then_some(s)
}

/// # Safety
/// Input must point to len readable bytes for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn ob_calendar_holiday_revision(
    input: *const u8,
    len: usize,
    year: u16,
) -> u32 {
    if input.is_null() || len > 65536 {
        return 0;
    }
    parse(unsafe { std::slice::from_raw_parts(input, len) }, year).map_or(0, |s| s.revision)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn civil_dates() {
        assert!(valid_date("2028-02-29", 2028));
        for s in [
            "2028-02-29",
            "2027-02-29",
            "2027-+1-01",
            "2027-01-00",
            "2027-04-31",
        ] {
            assert!(!valid_date(s, 2027));
        }
        assert!(!official("https://gov.cn@x.gov.cn/a"));
        assert!(!official("https://www.gov.cn.invalid/a"));
    }

    #[test]
    fn annual_snapshots() {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../calendar-holidays/cn/v1");
        let mut count = 0;
        for file in std::fs::read_dir(&path).unwrap() {
            let file = file.unwrap().path();
            if file.extension().and_then(|ext| ext.to_str()) != Some("json") {
                continue;
            }
            let name = file.file_name().unwrap().to_str().unwrap();
            let year = file.file_stem().unwrap().to_str().unwrap().parse().unwrap();
            assert_eq!(name, format!("{year}.json"));
            let s = parse(&std::fs::read(&file).unwrap(), year).expect(name);
            count += 1;
            if let Ok(base) = std::env::var("HOLIDAY_BASE") {
                let old = std::path::Path::new(&base).join(name);
                if old.exists() {
                    let prev = parse(&std::fs::read(old).unwrap(), year).expect(name);
                    if prev != s {
                        assert!(s.revision > prev.revision, "{name} must increase revision");
                        for (d, v) in &prev.days {
                            if s.days.get(d) != Some(v) {
                                println!("- {d} {v:?}");
                            }
                        }
                        for (d, v) in &s.days {
                            if prev.days.get(d) != Some(v) {
                                println!("+ {d} {v:?}");
                            }
                        }
                    }
                }
            }
        }
        assert!(count > 0);
    }
}
