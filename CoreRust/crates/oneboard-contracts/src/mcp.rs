//! Stateless JSON-RPC ingress. The native host owns connections, grants and lifetimes.
use crate::automation::MAX_FRAME_BYTES;
use serde::de::{self, Deserialize, MapAccess, SeqAccess, Visitor};
use serde_json::{json, Map, Value};
use std::fmt;

/// Reject duplicate members (including escaped spellings) before any protocol decision.
pub(crate) struct Unique(pub Value);
impl<'de> Deserialize<'de> for Unique {
    fn deserialize<D: de::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct Reader;
        impl<'de> Visitor<'de> for Reader {
            type Value = Unique;
            fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
                f.write_str("JSON with unique members")
            }
            fn visit_bool<E>(self, v: bool) -> Result<Unique, E> {
                Ok(Unique(v.into()))
            }
            fn visit_i64<E>(self, v: i64) -> Result<Unique, E> {
                Ok(Unique(v.into()))
            }
            fn visit_u64<E>(self, v: u64) -> Result<Unique, E> {
                Ok(Unique(v.into()))
            }
            fn visit_f64<E>(self, v: f64) -> Result<Unique, E> {
                Ok(Unique(v.into()))
            }
            fn visit_unit<E>(self) -> Result<Unique, E> {
                Ok(Unique(Value::Null))
            }
            fn visit_str<E>(self, v: &str) -> Result<Unique, E> {
                Ok(Unique(v.into()))
            }
            fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Unique, A::Error> {
                let mut values = Vec::new();
                while let Some(Unique(item)) = seq.next_element()? {
                    values.push(item);
                }
                Ok(Unique(Value::Array(values)))
            }
            fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Unique, A::Error> {
                let mut values = Map::new();
                while let Some(key) = map.next_key::<String>()? {
                    if values.contains_key(&key) {
                        return Err(de::Error::custom("duplicate"));
                    }
                    values.insert(key, map.next_value::<Unique>()?.0);
                }
                Ok(Unique(Value::Object(values)))
            }
        }
        deserializer.deserialize_any(Reader)
    }
}

fn string(v: &Value, limit: usize) -> bool {
    v.as_str()
        .is_some_and(|s| !s.is_empty() && s.len() <= limit && !s.chars().any(char::is_control))
}

fn valid_id(v: &Value) -> bool {
    string(v, 128) || v.as_i64().is_some_and(|i| i.unsigned_abs() < (1u64 << 53))
}

pub fn decode(line: &[u8]) -> Value {
    let invalid = |code: i32| json!({"kind":"error","code":code});
    if line.len() > MAX_FRAME_BYTES || line.contains(&b'\n') {
        return invalid(-32600);
    }
    let Ok(Unique(v)) = serde_json::from_slice(line) else {
        return invalid(-32700);
    };
    let id = &v["id"];
    if v["jsonrpc"] != "2.0"
        || !string(&v["method"], 128)
        || v.get("id").is_some() && !valid_id(id)
        || v.get("result").is_some()
        || v.get("error").is_some()
    {
        return invalid(-32600);
    }
    let method = v["method"].as_str().unwrap_or_default();
    let empty = json!({});
    let params = v.get("params").unwrap_or(&empty);
    if id.is_null() {
        return match method {
            "notifications/initialized" if params.is_object() => json!({"kind":"ready"}),
            "notifications/cancelled" if valid_id(&params["requestId"]) => {
                json!({"kind":"cancel","id":params["requestId"]})
            }
            _ => json!({"kind":"ignore"}),
        };
    }
    let error = |code: i32| json!({"kind":"error","id":id,"code":code});
    if !params.is_object() {
        return error(-32602);
    }
    match method {
        "initialize"
            if string(&params["protocolVersion"], 64)
                && params["capabilities"].is_object()
                && string(&params["clientInfo"]["name"], 256)
                && string(&params["clientInfo"]["version"], 128) =>
        {
            let version = match params["protocolVersion"].as_str() {
                Some(v @ ("2025-03-26" | "2025-06-18" | "2024-11-05")) => v,
                _ => "2025-11-25",
            };
            // Client-provided names, permissions and test flags never enter an authorization decision.
            json!({"kind":"initialize","id":id,"version":version})
        }
        "ping" => json!({"kind":"ping","id":id}),
        "tools/list" if params.get("cursor").is_none_or(|c| string(c, 256)) => {
            json!({"kind":"list","id":id,"cursor":params["cursor"]})
        }
        "tools/call"
            if string(&params["name"], 128)
                && params.get("task").is_none()
                && params.get("arguments").is_none_or(Value::is_object) =>
        {
            let args = params.get("arguments").unwrap_or(&empty);
            json!({"kind":"call","id":id,"name":params["name"],"arguments":args})
        }
        "initialize" | "tools/list" | "tools/call" => error(-32602),
        _ => error(-32601),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn invalid_frames_and_untrusted_identity_are_not_reflected() {
        for bytes in [
            br#"{"id":1,"\u0069d":2}"#.as_slice(),
            br#"{"p":{"x":1,"x":2}}"#,
            b"\xff",
        ] {
            assert_eq!(decode(bytes)["code"], -32700);
        }
        for id in [json!(true), json!(null), json!(1.5), json!(1u64 << 53)] {
            let msg = json!({"id":id,"jsonrpc":"2.0","method":"ping"});
            assert_eq!(decode(msg.to_string().as_bytes())["code"], -32600);
        }
        let result=decode(br#"{"jsonrpc":"2.0","method":"initialize","id":"1","params":{"clientInfo":{"name":"spoofed","version":"1"},"capabilities":{},"protocolVersion":"future","authorized":true}}"#);
        assert_eq!(
            result,
            json!({"kind":"initialize","id":"1","version":"2025-11-25"})
        );
        assert_eq!(decode(&vec![b' '; MAX_FRAME_BYTES + 1])["code"], -32600);
    }

    #[test]
    fn identifies_only_the_supported_stdio_methods() {
        let request = |method: &str, params: Value| {
            decode(
                json!({"jsonrpc":"2.0","method":method,"params":params,"id":7})
                    .to_string()
                    .as_bytes(),
            )
        };
        assert_eq!(
            request("tools/call", json!({"name":"x"})),
            json!({"kind":"call","id":7,"name":"x","arguments":{}})
        );
        assert_eq!(
            request("tools/call", json!({"name":"x","arguments":[]}))["code"],
            -32602
        );
        assert_eq!(
            request("tools/list", json!({"cursor":false}))["code"],
            -32602
        );
        assert_eq!(request("debug/grant", json!({}))["code"], -32601);
        assert_eq!(
            decode(
                br#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#
            ),
            json!({"kind":"cancel","id":7})
        );
    }
}
