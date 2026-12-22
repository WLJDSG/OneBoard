//! Lossless, local-only edits. The caller supplies bytes, owns backup and performs atomic I/O.
//! Neither caller-controlled MCP messages nor plugin actions can select this operation.
use crate::mcp::Unique;
use saphyr_parser::{Event, Parser};
use serde::Deserialize;
use serde_json::{json, value::RawValue, Map, Value};
use std::{collections::BTreeMap, ops::Range};
use toml_edit::ImDocument;

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Operation {
    Inspect,
    Configure,
    Remove,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Request {
    client: String,
    operation: Operation,
    marker: String,
    command: String,
    old_command: Option<String>,
    text: String,
}

struct Patch {
    span: Range<usize>,
    insert: String,
}
enum Slot {
    Empty(Patch),
    Owned { replace: Patch, remove: Patch },
}

type Check<T> = Result<T, &'static str>;
const INVALID: &str = "invalid";
const CONFLICT: &str = "conflict";
const NAME: &str = "oneboard";

pub fn plan(bytes: &[u8]) -> Value {
    let result = serde_json::from_slice::<Request>(bytes)
        .map_err(|_| INVALID)
        .and_then(|request| request.plan());
    result.unwrap_or_else(|state| json!({"state":state}))
}

impl Request {
    fn args(&self) -> Value {
        json!(["--client", self.client, "--entry", self.marker])
    }

    fn plan(mut self) -> Check<Value> {
        if self.text.len() > 220 * 1024
            || self.command.len() > 2048
            || !self.command.starts_with('/')
            || self.command.chars().any(char::is_control)
            || self.marker.len() != 36
            || !self
                .marker
                .bytes()
                .all(|b| b.is_ascii_hexdigit() || b == b'-')
        {
            return Err(INVALID);
        }
        let owned = self.old_command.is_some();
        let (state, patch) = match self.locate()? {
            Slot::Empty(add) => (
                "missing",
                (self.operation == Operation::Configure).then_some(add),
            ),
            Slot::Owned { replace, remove } => {
                let stale = self.old_command.as_deref() != Some(&self.command);
                let patch = match self.operation {
                    Operation::Remove => Some(remove),
                    Operation::Configure if stale => Some(replace),
                    _ => None,
                };
                (if stale { "stale" } else { "current" }, patch)
            }
        };
        let mut answer = json!({"state":state, "owned":owned});
        if let Some(edit) = patch {
            // A reversible edit may retain the removed OneBoard stanza, never an unrelated file.
            if edit.span.len() > 8192
                || edit.insert.len() > 8192
                || self.text.get(edit.span.clone()).is_none()
            {
                return Err(CONFLICT);
            }
            self.text.replace_range(edit.span.clone(), &edit.insert);
            if self.text.len() > 220 * 1024 {
                return Err(INVALID);
            }
            self.old_command = Some(self.command.clone());
            match (self.locate()?, self.operation) {
                (Slot::Owned { .. }, Operation::Configure)
                | (Slot::Empty(_), Operation::Remove) => (),
                _ => return Err(INVALID),
            }
            answer["patch"] =
                json!({"offset":edit.span.start,"count":edit.span.len(),"insert":edit.insert});
        }
        Ok(answer)
    }

    fn locate(&self) -> Check<Slot> {
        match self.client.as_str() {
            "workbuddy" | "antigravity" => self.json_slot(),
            "codex" => self.codex(),
            "deepseek" => self.deepseek(),
            _ => Err(INVALID),
        }
    }

    fn nl(&self) -> &'static str {
        if self.text.contains("\r\n") {
            "\r\n"
        } else {
            "\n"
        }
    }

    fn json_slot(&self) -> Check<Slot> {
        type Members<'a> = BTreeMap<String, &'a RawValue>;
        let text = &self.text;
        let payload = |command: &str| json!({"command":command, "args":self.args()});
        let entry = payload(&self.command);
        if text.trim().is_empty() {
            return Ok(Slot::Empty(Patch {
                span: text.len()..text.len(),
                insert: json!({"mcpServers":{NAME:entry}}).to_string() + self.nl(),
            }));
        }
        let Unique(root) = serde_json::from_str(text).map_err(|_| INVALID)?;
        let top: Members = serde_json::from_str(text).map_err(|_| INVALID)?;
        let servers = top.get("mcpServers").map(|s| s.get());
        let object = servers.unwrap_or(text.trim());
        let fields: Members = serde_json::from_str(object).map_err(|_| INVALID)?;
        let offset = |s: &str| s.as_ptr() as usize - text.as_ptr() as usize;
        if servers.is_some() {
            for (name, raw) in &fields {
                let existing = &root["mcpServers"][name];
                if name != NAME {
                    if name.eq_ignore_ascii_case(NAME) || existing["command"] == self.command {
                        return Err(CONFLICT);
                    }
                    continue;
                }
                let command = self.old_command.as_deref().ok_or(CONFLICT)?;
                if existing != &payload(command) {
                    return Err(CONFLICT);
                }
                let begin = offset(raw.get());
                let end = begin + raw.get().len();
                let delimiter = text[..begin].rfind([',', '{']).ok_or(INVALID)?;
                let key = text[delimiter + 1..begin]
                    .trim()
                    .strip_suffix(':')
                    .ok_or(INVALID)?
                    .trim();
                if key != "\"oneboard\"" {
                    return Err(CONFLICT);
                }
                let after = end + text[end..].len() - text[end..].trim_start().len();
                let span = if text[after..].starts_with(',') {
                    delimiter + 1..after + 1
                } else if text[delimiter..].starts_with(',') {
                    delimiter..end
                } else {
                    delimiter + 1..end
                };
                return Ok(Slot::Owned {
                    replace: Patch {
                        span: begin..end,
                        insert: entry.to_string(),
                    },
                    remove: Patch {
                        span,
                        insert: String::new(),
                    },
                });
            }
        }
        let pair = if servers.is_some() {
            format!("    \"oneboard\": {entry}")
        } else {
            format!("  \"mcpServers\": {{\"oneboard\": {entry}}}")
        };
        let at = offset(object) + 1;
        let comma = if fields.is_empty() { "" } else { "," };
        Ok(Slot::Empty(Patch {
            span: at..at,
            insert: format!("{}{pair}{comma}", self.nl()),
        }))
    }

    fn codex_block(&self, command: &str) -> String {
        format!("[mcp_servers.oneboard]\ncommand = {}\nargs = {}\nstartup_timeout_sec = 95\ntool_timeout_sec = 75\n",
            json!(command),self.args()).replace('\n',self.nl())
    }

    fn codex(&self) -> Check<Slot> {
        let doc = ImDocument::parse(self.text.as_str()).map_err(|_| INVALID)?;
        let block = self.codex_block(&self.command);
        if let Some(group) = doc.get("mcp_servers") {
            let servers = group.as_table().ok_or(INVALID)?;
            for (name, table) in servers.iter() {
                if name != NAME {
                    if name.eq_ignore_ascii_case(NAME)
                        || table.get("command").and_then(|v| v.as_str())
                            == Some(self.command.as_str())
                    {
                        return Err(CONFLICT);
                    }
                    continue;
                }
                let original = self.codex_block(self.old_command.as_deref().ok_or(CONFLICT)?);
                let begin = table.span().ok_or(CONFLICT)?.start;
                if !self.text[begin..].starts_with(&original)
                    || table.as_table().is_none_or(|t| t.len() != 4)
                {
                    return Err(CONFLICT);
                }
                let span = begin..begin + original.len();
                return Ok(Slot::Owned {
                    replace: Patch {
                        span: span.clone(),
                        insert: block,
                    },
                    remove: Patch {
                        span,
                        insert: String::new(),
                    },
                });
            }
        }
        let at = self.text.len();
        let separator = if self.text.is_empty() || self.text.ends_with('\n') {
            ""
        } else {
            self.nl()
        };
        Ok(Slot::Empty(Patch {
            span: at..at,
            insert: format!("{separator}{block}"),
        }))
    }

    fn dsh_block(&self, command: &str) -> String {
        // An independent Cordis insert leaves inherited manager servers intact.
        format!("- insert:\n    - id: oneboard-mcp\n      name: '@deepseek-ai/dsh-mcp-client'\n      config:\n        serverName: oneboard\n        transport: stdio\n        command: {}\n        args: {}\n        startupTimeoutMs: 95000\n        toolCallTimeoutMs: 75000\n        reconnect:\n          enabled: false\n",json!(command),self.args()).replace('\n',self.nl())
    }

    fn deepseek(&self) -> Check<Slot> {
        let text = &self.text;
        let rows = yaml_rows(text)?;
        let block = self.dsh_block(&self.command);
        if let Some(row) = rows.iter().find(|row| dsh_conflict(row, &self.command)) {
            let original = self.dsh_block(self.old_command.as_deref().ok_or(CONFLICT)?);
            if yaml_rows(&original)?.first() != Some(row) {
                return Err(CONFLICT);
            }
            let mut matches = text
                .match_indices(&original)
                .filter(|(i, _)| *i == 0 || text[..*i].ends_with('\n'));
            let start = matches.next().ok_or(CONFLICT)?.0;
            if matches.next().is_some()
                || rows
                    .iter()
                    .filter(|r| dsh_conflict(r, &self.command))
                    .count()
                    != 1
            {
                return Err(CONFLICT);
            }
            let span = start..start + original.len();
            return Ok(Slot::Owned {
                replace: Patch {
                    span: span.clone(),
                    insert: block,
                },
                remove: Patch {
                    span,
                    // A later edit to the rest of the file invalidates the exact undo.
                    // Cordis still requires an array after removing the sole entry.
                    insert: if rows.len() == 1 {
                        format!("[]{}", self.nl())
                    } else {
                        String::new()
                    },
                },
            });
        }
        let end = text.len();
        if rows.is_empty() {
            // Desktop creates a commented template ending in an empty flow array.
            // Replace just that line, keeping the header, inline and trailing comments.
            let mut start = 0;
            for line in text.split_inclusive('\n') {
                let content = line.split_once('#').map_or(line, |(before, _)| before);
                let array = content.trim();
                if array
                    .strip_prefix('[')
                    .and_then(|s| s.strip_suffix(']'))
                    .is_some_and(|inside| inside.trim().is_empty())
                {
                    return Ok(Slot::Empty(Patch {
                        span: start..start + content.len(),
                        insert: block,
                    }));
                }
                start += line.len();
            }
        }
        let separator = if text.is_empty() || text.ends_with('\n') {
            ""
        } else {
            self.nl()
        };
        Ok(Slot::Empty(Patch {
            span: end..end,
            insert: format!("{separator}{block}"),
        }))
    }
}

fn dsh_conflict(value: &Value, command: &str) -> bool {
    match value {
        Value::Object(map) => map.iter().any(|(k, v)| {
            let s = v.as_str().unwrap_or_default();
            (k == "serverName" && s.eq_ignore_ascii_case(NAME))
                || (k == "id" && s.eq_ignore_ascii_case("oneboard-mcp"))
                || (k == "servers"
                    && v.as_object()
                        .is_some_and(|m| m.keys().any(|n| n.eq_ignore_ascii_case(NAME))))
                || (k == "command" && s == command)
                || dsh_conflict(v, command)
        }),
        Value::Array(a) => a.iter().any(|v| dsh_conflict(v, command)),
        _ => false,
    }
}

// Read only scalar structure. Never expand aliases, evaluate Cordis expressions or rewrite user YAML.
fn yaml_rows(text: &str) -> Check<Vec<Value>> {
    if text
        .lines()
        .all(|s| s.trim().is_empty() || s.trim().starts_with('#'))
    {
        return Ok(Vec::new());
    }
    let mut parser = Parser::new_from_str(text);
    let mut read = || {
        parser
            .next()
            .and_then(Result::ok)
            .map(|pair| pair.0)
            .ok_or(INVALID)
    };
    if !matches!(read()?, Event::StreamStart) || !matches!(read()?, Event::DocumentStart(_)) {
        return Err(INVALID);
    }
    let first = read()?;
    let Value::Array(rows) = yaml_value(&mut read, first, 0)? else {
        return Err(INVALID);
    };
    if !matches!(read()?, Event::DocumentEnd) || !matches!(read()?, Event::StreamEnd) {
        return Err(INVALID);
    }
    Ok(rows)
}

fn yaml_value<'a>(
    read: &mut impl FnMut() -> Check<Event<'a>>,
    event: Event<'a>,
    depth: u8,
) -> Check<Value> {
    if depth >= 48 {
        return Err(INVALID);
    }
    match event {
        Event::Scalar(s, _, 0, None) => Ok(Value::String(s.into_owned())),
        Event::MappingStart(0, None) => {
            let mut fields = Map::new();
            loop {
                let next = read()?;
                if matches!(next, Event::MappingEnd) {
                    break;
                }
                let Event::Scalar(key, _, 0, None) = next else {
                    return Err(INVALID);
                };
                if fields.contains_key(key.as_ref()) || key == "<<" {
                    return Err(INVALID);
                }
                let item = read()?;
                fields.insert(key.into_owned(), yaml_value(read, item, depth + 1)?);
            }
            Ok(Value::Object(fields))
        }
        Event::SequenceStart(0, None) => {
            let mut values = Vec::new();
            loop {
                let next = read()?;
                if matches!(next, Event::SequenceEnd) {
                    break;
                }
                values.push(yaml_value(read, next, depth + 1)?);
            }
            Ok(Value::Array(values))
        }
        _ => Err(INVALID),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const COMMAND: &str = "/Applications/OneBoard.app/Contents/Helpers/OneBoardMCP";
    fn edit(client: &str, text: &str, op: &str, old: Option<&str>) -> Value {
        let mut request = json!({"client":client,"text":text,"operation":op,"command":COMMAND,
            "marker":"0940e766-42ea-4736-9134-ac724bf98844"});
        if let Some(old) = old {
            request["oldCommand"] = json!(old);
        }
        plan(&serde_json::to_vec(&request).unwrap())
    }
    fn apply(text: &str, result: Value) -> String {
        let patch = &result["patch"];
        let start = patch["offset"]
            .as_u64()
            .unwrap_or_else(|| panic!("no patch {result:?}")) as usize;
        let end = start + patch["count"].as_u64().unwrap() as usize;
        let mut s = text.to_owned();
        s.replace_range(start..end, patch["insert"].as_str().unwrap());
        s
    }

    #[test]
    fn four_clients_install_repair_and_remove_without_reformatting_others() {
        for (client,text) in [
           ("codex","# 账户本机配置\r\n[mcp_servers.already]\r\ncommand='other'\r\n"),
           ("workbuddy","{ \"mcpServers\": {\"保留\":{\"command\":\"other\"}},\"active\":true}"),
           ("antigravity","{\n \"mcpServers\" : { \"existing\" : {\"command\":\"other\"} }\n}"),
           ("deepseek","# 其他配置\n- id: mcp-manager\n  config:\n    servers:\n      other: {command: \"other\"}\n")
        ] {
            let installed=apply(text,edit(client,text,"configure",None));
            assert_eq!(edit(client,&installed,"inspect",None)["state"],CONFLICT);
            let check=edit(client,&installed,"configure",Some(COMMAND));
            assert_eq!(check["state"],"current");
            assert!(check.get("patch").is_none());
            let moved=installed.replace(COMMAND,"/old/OneBoardMCP");
            let repaired=apply(&moved,edit(client,&moved,"configure",Some("/old/OneBoardMCP")));
            assert_eq!(repaired,installed);
            let changed=installed.replace(COMMAND,"/user/edited");
            assert_eq!(edit(client,&changed,"remove",Some(COMMAND))["state"],CONFLICT);
            let restored=apply(&installed,edit(client,&installed,"remove",Some(COMMAND)));
            assert_eq!(restored,text,"{client}");
            let from_empty=apply("",edit(client,"","configure",None));
            assert_eq!(edit(client,&from_empty,"inspect",Some(COMMAND))["state"],"current");
        }
    }

    #[test]
    fn deepseek_fresh_profile_keeps_template_and_later_comments() {
        for (text, header) in [
            ("# 桌面插件\r\n# 保留\r\n[]\r\n", "# 桌面插件\r\n# 保留\r\n"),
            ("# first\n  [ ]  # 保留\n", "# first\n"),
            ("# first\n[]\n# 保留\n", "# first\n"),
        ] {
            let installed = apply(text, edit("deepseek", text, "configure", None));
            assert!(installed.starts_with(header) && installed.contains("# 保留"));
            assert_eq!(yaml_rows(&installed).unwrap().len(), 1);
            let changed = format!("{installed}# later\n");
            let removed = apply(
                &changed,
                edit("deepseek", &changed, "remove", Some(COMMAND)),
            );
            assert!(removed.starts_with(header) && removed.contains("# 保留"));
            assert!(removed.contains("[]") && removed.ends_with("# later\n"));
            assert!(yaml_rows(&removed).unwrap().is_empty());
            assert_eq!(
                edit("deepseek", &removed, "inspect", None)["state"],
                "missing"
            );
        }
    }

    #[test]
    fn broken_duplicate_and_foreign_settings_never_get_a_patch() {
        for (client, file) in [
            ("codex", "[mcp_servers.oneboard]\ncommand='mine'"),
            ("codex", "[broken"),
            ("workbuddy", r#"{"mcpServers":{},"mcpServers":{}}"#),
            (
                "antigravity",
                r#"{"mcpServers":{"OneBoard":{"command":"mine"}}}"#,
            ),
            (
                "deepseek",
                "- id: mcp-manager\n  config: {servers: {oneboard: {}}}\n",
            ),
            ("deepseek", "- id: a\n  config: !!js 'no'\n"),
            ("other", "{}"),
        ] {
            for op in ["configure", "remove"] {
                let result = edit(client, file, op, None);
                assert!([json!(INVALID), json!(CONFLICT)].contains(&result["state"]));
                assert!(result.get("patch").is_none());
            }
        }
    }
}
