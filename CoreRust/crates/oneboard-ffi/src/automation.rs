//! Pure protocol operations. No provider discovery, permissions, storage or I/O.
use oneboard_contracts::automation::{
    conforms, descriptors, ActionError, ActionRequest, MAX_FRAME_BYTES,
};
use oneboard_text_core::{format_json, sha256_hex};
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub(crate) fn run(input: &[u8]) -> Value {
    if let Some(line) = input.strip_prefix(b"mcp\n") {
        return oneboard_contracts::mcp::decode(line);
    }
    if let Some(bytes) = input.strip_prefix(b"fingerprint\n") {
        return json!({"fingerprint":sha256_hex(bytes)});
    }
    if let Some(bytes) = input.strip_prefix(b"clientConfig\n") {
        return oneboard_contracts::mcp_config::plan(bytes);
    }
    if let Some(key) = input.strip_prefix(b"subject\n") {
        let hash = sha256_hex(key);
        return json!({"subject":format!("{}-{}-8{}-a{}-{}", &hash[..8], &hash[8..12],
            &hash[13..16], &hash[17..20], &hash[20..32])});
    }
    let Ok(command) = serde_json::from_slice::<Value>(input) else {
        return json!({"error":ActionError::InvalidInput});
    };
    let tools = descriptors();
    if command["op"] == "catalog" {
        return json!({"tools":tools, "frameLimit":MAX_FRAME_BYTES});
    }
    let Some(desc) = tools.iter().find(|d| command["name"] == d.name) else {
        return json!({"error":ActionError::Denied});
    };
    if command["op"] == "check" {
        return json!({"valid":conforms(&command["value"],&desc.output_schema)});
    }
    let request = ActionRequest {
        name: desc.name.into(),
        arguments: command["value"].clone(),
    };
    let Ok(args) = desc.normalize(request) else {
        return json!({"error":ActionError::InvalidInput});
    };
    if command["op"] == "format" && desc.action_id == "text.format_json" {
        let input = args["text"].as_str().unwrap_or("");
        let compact = args["compact"].as_bool().unwrap_or(false);
        return match format_json(input, compact) {
            Ok(text) if text.len() <= MAX_FRAME_BYTES => json!({"result":{"text":text}}),
            Ok(_) => json!({"error":ActionError::InvalidInput}),
            Err(_) => {
                // Never return the parser diagnostic, which may include the offending value.
                let err = serde_json::from_str::<Value>(input).err();
                json!({"error":ActionError::InvalidInput,"line":err.as_ref().map(|e|e.line()),
                       "column":err.as_ref().map(|e|e.column())})
            }
        };
    }
    if command["op"] != "normalize" {
        return json!({"error":ActionError::Denied});
    }
    // All v1 arguments are scalars. Canonical field ordering also works with preserve_order.
    let Some(fields) = args.as_object() else {
        return json!({"error":ActionError::InvalidInput});
    };
    let ordered: BTreeMap<_, _> = fields.iter().collect();
    let Ok(bytes) = serde_json::to_vec(&ordered) else {
        return json!({"error":ActionError::InvalidInput});
    };
    let digest = sha256_hex(&bytes);
    json!({"args":args,"digest":digest})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalized_digests_and_output_checks_are_stable() {
        let request = |v: Value| run(&serde_json::to_vec(&v).unwrap());
        let name = "oneboard_todo_create";
        let a = request(
            json!({"op":"normalize","name":name,"value":{"text":" 测试 ","idempotencyKey":"k"}}),
        );
        let b = request(
            json!({"op":"normalize","name":name,"value":{"idempotencyKey":"k","text":"测试"}}),
        );
        assert_eq!(a["digest"], b["digest"]);
        assert_eq!(a["digest"].as_str().unwrap().len(), 64);
        assert_eq!(a["args"]["text"], "测试");
        assert_eq!(
            request(json!({"op":"format","name":name,"value":a["args"]}))["error"],
            "DENIED"
        );
        assert_eq!(
            request(
                json!({"op":"check","name":name,"value":{"id":"x","completed":false,"revision":1,"text":"hidden"}})
            )["valid"],
            false
        );
        let invalid = request(
            json!({"op":"format","name":"oneboard_text_format_json","value":{"text":"{private-"}}),
        );
        assert_eq!(invalid["error"], "INVALID_INPUT");
        assert!(!invalid.to_string().contains("private"));
    }
}
