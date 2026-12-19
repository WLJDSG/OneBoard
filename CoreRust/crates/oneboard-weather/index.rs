//! Build one bounded, local index from GeoNames cities15000 and admin1CodesASCII.
use std::{
    collections::HashMap,
    ffi::{c_char, CString},
    io::{Cursor, Read},
};

fn localized<'a>(aliases: &'a str, fallback: &'a str, cn: bool) -> &'a str {
    let names = aliases.split(',').filter(|s| {
        (2..=18).contains(&s.chars().count()) && s.chars().all(|c| ('一'..='鿿').contains(&c))
    });
    if cn {
        if let Some(name) = names
            .clone()
            .filter_map(|s| s.strip_suffix('市'))
            .find(|s| s.chars().count() > 1 && names.clone().any(|n| n == *s))
        {
            return name;
        }
    }
    names.into_iter().next().unwrap_or(fallback)
}

fn compact(cities: &str, admin: &str) -> Option<CString> {
    let regions: HashMap<_, _> = admin
        .lines()
        .filter_map(|line| {
            let mut f = line.split('\t');
            Some((f.next()?, f.next()?))
        })
        .collect();
    if !(1000..=10000).contains(&regions.len()) {
        return None;
    }
    let translations: HashMap<_, _> = include_str!("regions-zh.tsv")
        .lines()
        .filter_map(|l| l.split_once('\t'))
        .collect();
    let mut rows = Vec::new();
    let mut size = 0;
    for line in cities.lines() {
        let f: Vec<_> = line.splitn(20, '\t').collect();
        if f.len() != 19
            || f[8].len() != 2
            || f[17].is_empty()
            || matches!(f[7], "PPLX" | "PPLS" | "PPLH" | "PPLQ")
        {
            continue;
        }
        if !(f[4].parse::<f64>().ok()?.abs() <= 90. && f[5].parse::<f64>().ok()?.abs() <= 180.)
            || f[3].len() > 65536
        {
            return None;
        }
        let country = f[8];
        let region = regions
            .get(format!("{}.{}", country, f[10]).as_str())
            .copied()
            .unwrap_or("");
        let zh = if country == "CN" {
            translations.get(region).copied().unwrap_or(region)
        } else {
            region
        };
        let name = localized(f[3], f[1], country == "CN");
        let row = [
            country, region, zh, f[0], f[1], name, f[4], f[5], f[17], f[14],
        ]
        .join("\t");
        size += row.len() + 1;
        if size > 6_000_000 || rows.len() >= 50000 {
            return None;
        }
        rows.push((f[14].parse::<u64>().ok()?, row));
    }
    if rows.len() < 20000 {
        return None;
    }
    rows.sort_by_key(|r| std::cmp::Reverse(r.0));
    let mut out = String::with_capacity(size);
    for (_, row) in rows {
        out.push_str(&row);
        out.push('\n');
    }
    CString::new(out).ok()
}
fn index(archive: &[u8], admin: &[u8]) -> Option<CString> {
    let mut zip = zip::ZipArchive::new(Cursor::new(archive)).ok()?;
    if zip.len() != 1 {
        return None;
    }
    let mut cities = String::new();
    zip.by_name("cities15000.txt")
        .ok()?
        .take(16_000_001)
        .read_to_string(&mut cities)
        .ok()?;
    if cities.len() > 16_000_000 {
        return None;
    }
    compact(&cities, std::str::from_utf8(admin).ok()?)
}
/// # Safety
/// Both input buffers must be readable for the supplied lengths. Release with ob_weather_free.
#[no_mangle]
pub unsafe extern "C" fn ob_weather_index(
    data: *const u8,
    len: usize,
    admin: *const u8,
    n: usize,
) -> *mut c_char {
    if data.is_null() || admin.is_null() || len > 8_000_000 || n > 1_000_000 {
        return std::ptr::null_mut();
    }
    unsafe {
        index(
            std::slice::from_raw_parts(data, len),
            std::slice::from_raw_parts(admin, n),
        )
    }
    .map_or(std::ptr::null_mut(), CString::into_raw)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_invalid_downloads() {
        assert!(index(b"<html>", b"").is_none());
        assert!(compact("", "broken").is_none());
        assert_eq!(localized("宝安,深圳,深圳市", "Shenzhen", true), "深圳");
    }
}
