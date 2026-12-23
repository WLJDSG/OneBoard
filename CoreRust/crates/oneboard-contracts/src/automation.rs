//! Versioned, opt-in automation contracts. A descriptor never confers authority.
//! The same schemas constrain discovery, incoming arguments and returned fields.
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeSet;

pub const MAX_TEXT_BYTES: usize = 64 * 1024;
pub const MAX_FRAME_BYTES: usize = 256 * 1024;

#[derive(Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum ActionError {
    InvalidInput,
    Denied,
    PermissionRequired,
    PluginDisabled,
    Conflict,
    Busy,
    Cancelled,
    Timeout,
    OutcomeUnknown,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ActionDescriptor {
    pub action_id: &'static str,
    pub name: &'static str,
    pub provider_id: &'static str,
    pub scope: &'static str,
    pub description: &'static str,
    pub risk: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub required_plugin: Option<&'static str>,
    pub contract_version: u32,
    pub write: bool,
    pub min_host_version: &'static str,
    pub min_provider_version: &'static str,
    pub timeout_ms: u32,
    pub execution: &'static str,
    pub input_schema: Value,
    pub output_schema: Value,
}

#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ActionRequest {
    pub name: String,
    pub arguments: Value,
}

fn object(properties: Value, required: &[&str]) -> Value {
    json!({"type":"object","properties":properties,"required":required,"additionalProperties":false})
}

fn string(max: usize) -> Value {
    json!({"type":"string","minLength":1,"maxLength":max,"x-maxBytes":max,"pattern":"\\S"})
}

fn opt_string(max: usize) -> Value {
    json!({"type":"string","minLength":0,"maxLength":max,"x-maxBytes":max})
}

fn string_enum(values: &[&str]) -> Value {
    let max = values.iter().map(|v| v.len()).max().unwrap_or(1);
    json!({"type":"string","minLength":1,"maxLength":max,"x-maxBytes":max,"enum":values})
}

/// Only this restricted JSON Schema subset is used by the built-in descriptors.
/// Unknown types, unknown fields and null values fail closed.
pub fn conforms(value: &Value, schema: &Value) -> bool {
    match schema["type"].as_str() {
        Some("object") => {
            let (Some(fields), Some(properties), Some(required)) = (
                value.as_object(),
                schema["properties"].as_object(),
                schema["required"].as_array(),
            ) else {
                return false;
            };
            fields
                .iter()
                .all(|(k, v)| properties.get(k).is_some_and(|s| conforms(v, s)))
                && required
                    .iter()
                    .all(|k| k.as_str().is_some_and(|s| fields.contains_key(s)))
        }
        Some("array") => value.as_array().is_some_and(|items| {
            items.len() <= schema["maxItems"].as_u64().unwrap_or(0) as usize
                && items.iter().all(|item| conforms(item, &schema["items"]))
        }),
        Some("string") => value.as_str().is_some_and(|s| {
            let allow_empty = schema["minLength"].as_u64() == Some(0);
            let non_empty_ok = allow_empty || !s.trim().is_empty();
            let enum_ok = match schema["enum"].as_array() {
                Some(allowed) => allowed.iter().any(|v| v.as_str() == Some(s)),
                None => true,
            };
            non_empty_ok
                && enum_ok
                && !s.contains('\0')
                && s.len() <= schema["x-maxBytes"].as_u64().unwrap_or(0) as usize
        }),
        Some("integer") => {
            if let Some(min_i64) = schema.get("minimum").and_then(Value::as_i64).filter(|&m| m < 0) {
                let max_i64 = schema.get("maximum").and_then(Value::as_i64).unwrap_or(0);
                value.as_i64().is_some_and(|n| n >= min_i64 && n <= max_i64)
            } else {
                value.as_u64().is_some_and(|n| {
                    n >= schema["minimum"].as_u64().unwrap_or(1)
                        && n <= schema["maximum"].as_u64().unwrap_or(0)
                })
            }
        }
        Some("boolean") => value.is_boolean(),
        _ => false,
    }
}

impl ActionDescriptor {
    pub fn normalize(&self, mut request: ActionRequest) -> Result<Value, ActionError> {
        if self.name != request.name || !conforms(&request.arguments, &self.input_schema) {
            return Err(ActionError::InvalidInput);
        }
        if self.action_id == "todo.create" {
            if let Some(text) = request.arguments["text"].as_str() {
                request.arguments["text"] = json!(text.trim());
            }
        }
        for (field, property) in self.input_schema["properties"]
            .as_object()
            .into_iter()
            .flatten()
        {
            if request.arguments.get(field).is_none() {
                if let Some(default) = property.get("default") {
                    request.arguments[field] = default.clone();
                }
            }
        }
        Ok(request.arguments)
    }
}

struct EntrySpec {
    action_id: &'static str,
    name: &'static str,
    provider_id: &'static str,
    scope: &'static str,
    description: &'static str,
    risk: &'static str,
    required_plugin: Option<&'static str>,
    write: bool,
    min_provider_version: Option<&'static str>,
    input_schema: Value,
    output_schema: Value,
}

fn host_entry(
    action_id: &'static str,
    name: &'static str,
    scope: &'static str,
    description: &'static str,
    risk: &'static str,
    required_plugin: Option<&'static str>,
    input_schema: Value,
    output_schema: Value,
) -> EntrySpec {
    EntrySpec {
        action_id,
        name,
        provider_id: "host",
        scope,
        description,
        risk,
        required_plugin,
        write: false,
        min_provider_version: None,
        input_schema,
        output_schema,
    }
}

fn host_write_entry(
    action_id: &'static str,
    name: &'static str,
    scope: &'static str,
    description: &'static str,
    risk: &'static str,
    required_plugin: Option<&'static str>,
    input_schema: Value,
    output_schema: Value,
) -> EntrySpec {
    EntrySpec {
        action_id,
        name,
        provider_id: "host",
        scope,
        description,
        risk,
        required_plugin,
        write: true,
        min_provider_version: None,
        input_schema,
        output_schema,
    }
}

pub fn descriptors() -> Vec<ActionDescriptor> {
    let id = string(128);
    let path_str = string(1024);
    let text = string(MAX_TEXT_BYTES);
    let opt_text = opt_string(MAX_TEXT_BYTES);
    let boolean = json!({"type":"boolean"});
    let revision = json!({"type":"integer","minimum":1,"maximum":9007199254740991_u64});
    let record = object(
        json!({"id":id,"completed":boolean,"revision":revision}),
        &["id", "completed", "revision"],
    );
    let plugin = object(
        json!({"id":id,"version":string(64),"enabled":boolean}),
        &["id", "version", "enabled"],
    );
    let opened = object(
        json!({"opened":boolean,"target":string(128)}),
        &["opened", "target"],
    );
    let summary_out = object(
        json!({"plugin":id,"enabled":boolean,"summary":string(MAX_TEXT_BYTES)}),
        &["plugin", "enabled", "summary"],
    );
    let todos = "com.oneboard.plugin.todo";
    let text_tools = "com.oneboard.plugin.text-tools";
    let empty_in = object(json!({}), &[]);

    let entries: Vec<EntrySpec> = vec![
        // --- Host (11) ---
        host_entry(
            "plugin.list",
            "oneboard_plugin_list",
            "plugins.read",
            "List visible plugins.",
            "safe",
            None,
            object(
                json!({"cursor":id,"limit":{"type":"integer","minimum":1,"maximum":50,"default":20}}),
                &[],
            ),
            object(
                json!({"plugins":{"type":"array","maxItems":50,"items":plugin},"nextCursor":id}),
                &["plugins"],
            ),
        ),
        host_entry(
            "host.status",
            "oneboard_host_status",
            "host.read",
            "Read OneBoard version, active screens, and plugin count.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "version":string(64),
                    "build":string(64),
                    "screenCount":{"type":"integer","minimum":0,"maximum":16},
                    "enabledPluginCount":{"type":"integer","minimum":0,"maximum":100}
                }),
                &["version", "build", "screenCount", "enabledPluginCount"],
            ),
        ),
        host_entry(
            "host.open",
            "oneboard_host_open",
            "host.ui",
            "Open a OneBoard settings page or surface.",
            "confirm",
            None,
            object(
                json!({"target":string_enum(&[
                    "settings", "general", "plugins", "shortcuts", "menuBar",
                    "files", "schedule", "clipboard", "screenshot", "ai",
                    "network", "appearance", "authorization", "backup", "apps"
                ])}),
                &["target"],
            ),
            opened.clone(),
        ),
        host_write_entry(
            "host.set_appearance",
            "oneboard_host_set_appearance",
            "host.ui",
            "Switch OneBoard appearance mode.",
            "confirm",
            None,
            object(
                json!({"mode":string_enum(&["system", "light", "dark"])}),
                &["mode"],
            ),
            object(
                json!({"applied":boolean,"mode":string_enum(&["system", "light", "dark"])}),
                &["applied", "mode"],
            ),
        ),
        host_entry(
            "access.self",
            "oneboard_access_self",
            "access.read",
            "Read the calling client's own granted scopes and session status without viewing other clients or modifying permissions.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "scopes":{"type":"array","maxItems":100,"items":string(64)},
                    "paused":boolean,
                    "expiresInSeconds":{"type":"integer","minimum":0,"maximum":86400}
                }),
                &["scopes", "paused", "expiresInSeconds"],
            ),
        ),
        host_entry(
            "host.settings_pages",
            "oneboard_settings_pages",
            "host.read",
            "List visible OneBoard settings pages and their availability.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "pages":{"type":"array","maxItems":64,"items":object(
                        json!({"id":string(128),"title":string(128),"visible":boolean}),
                        &["id", "title", "visible"],
                    )}
                }),
                &["pages"],
            ),
        ),
        host_entry(
            "host.shortcuts_list",
            "oneboard_shortcuts_list",
            "host.read",
            "List registered quick-launch shortcut slots without synthesizing keyboard events or changing bindings.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "shortcuts":{"type":"array","maxItems":64,"items":object(
                        json!({"id":string(64),"provider":string(64),"enabled":boolean}),
                        &["id", "provider", "enabled"],
                    )}
                }),
                &["shortcuts"],
            ),
        ),
        host_entry(
            "host.menu_layout",
            "oneboard_menu_layout",
            "host.read",
            "Read the current menu bar panel entry IDs and visibility.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "entries":{"type":"array","maxItems":32,"items":object(
                        json!({"id":string(64),"visible":boolean}),
                        &["id", "visible"],
                    )}
                }),
                &["entries"],
            ),
        ),
        host_entry(
            "host.services_health",
            "oneboard_services_health",
            "host.read",
            "Read non-sensitive health status of authorized host services and memory pressure.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "memoryPressure":string_enum(&["normal", "warning", "critical"]),
                    "enabledPluginCount":{"type":"integer","minimum":0,"maximum":100},
                    "pendingRestartCount":{"type":"integer","minimum":0,"maximum":100},
                    "safeMode":boolean
                }),
                &["memoryPressure", "enabledPluginCount", "pendingRestartCount", "safeMode"],
            ),
        ),
        host_entry(
            "host.storage_summary",
            "oneboard_storage_summary",
            "host.read",
            "Read storage category summary without exposing raw database contents, backups, or deleting files.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "appSupportExists":boolean,
                    "diskFreeGB":{"type":"integer","minimum":0,"maximum":1000000},
                    "note":string(256)
                }),
                &["appSupportExists", "diskFreeGB", "note"],
            ),
        ),
        host_entry(
            "host.updates_state",
            "oneboard_updates_state",
            "host.read",
            "Read installed app version and update verification state without claiming offline cache is latest.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "currentVersion":string(64),
                    "currentBuild":string(64),
                    "checkStatus":string_enum(&["unchecked", "offline", "cached"])
                }),
                &["currentVersion", "currentBuild", "checkStatus"],
            ),
        ),
        host_entry(
            "host.sync_state",
            "oneboard_sync_state",
            "host.read",
            "Read read-only cloud sync state summary without exposing record contents or triggering sync.",
            "safe",
            None,
            empty_in.clone(),
            object(
                json!({
                    "enabled":boolean,
                    "queueCount":{"type":"integer","minimum":0,"maximum":100000},
                    "errorCategory":string(64)
                }),
                &["enabled", "queueCount", "errorCategory"],
            ),
        ),
        host_entry(
            "host.plugin_detail",
            "oneboard_plugin_detail",
            "plugins.read",
            "Read version, enabled state, restart status, and restriction summary for a single plugin ID.",
            "safe",
            None,
            object(json!({"id":id}), &["id"]),
            object(
                json!({
                    "id":id,
                    "installed":boolean,
                    "version":string(64),
                    "enabled":boolean,
                    "pendingRestart":boolean,
                    "restriction":string(128)
                }),
                &["id", "installed", "version", "enabled", "pendingRestart", "restriction"],
            ),
        ),
        host_entry(
            "host.shortcut_check",
            "oneboard_shortcut_check",
            "host.read",
            "Check whether a quick-launch shortcut ID is registered without synthesizing keyboard events.",
            "safe",
            None,
            object(json!({"shortcutId":string(64)}), &["shortcutId"]),
            object(
                json!({"shortcutId":string(64),"registered":boolean,"provider":string(64),"enabled":boolean}),
                &["shortcutId", "registered", "provider", "enabled"],
            ),
        ),
        host_entry(
            "job.status",
            "oneboard_job_status",
            "jobs.read",
            "Read the status and progress of a subject-bound long-running automation job.",
            "safe",
            None,
            object(json!({"jobRef":id}), &["jobRef"]),
            object(
                json!({
                    "jobRef":id,
                    "kind":string(64),
                    "state":string_enum(&["queued", "running", "waitingForUser", "succeeded", "failed", "cancelled", "expired"]),
                    "progress":{"type":"integer","minimum":0,"maximum":100},
                    "message":opt_string(256)
                }),
                &["jobRef", "kind", "state", "progress", "message"],
            ),
        ),
        host_write_entry(
            "job.cancel",
            "oneboard_job_cancel",
            "jobs.write",
            "Cancel a subject-bound long-running automation job and release temporary resources.",
            "confirm",
            None,
            object(json!({"jobRef":id}), &["jobRef"]),
            object(json!({"jobRef":id,"cancelled":boolean}), &["jobRef", "cancelled"]),
        ),
        // --- text-tools (4) ---
        EntrySpec {
            action_id: "text.format_json",
            name: "oneboard_text_format_json",
            provider_id: text_tools,
            scope: "text.format",
            description: "Format supplied JSON.",
            risk: "safe",
            required_plugin: Some(text_tools),
            write: false,
            min_provider_version: None,
            input_schema: object(
                json!({"text":text,"compact":{"type":"boolean","default":false}}),
                &["text"],
            ),
            output_schema: object(json!({"text":string(MAX_FRAME_BYTES)}), &["text"]),
        },
        host_entry(
            "text.transform",
            "oneboard_text_transform",
            "text.format",
            "Run local text utilities (base64, url, sha256, uuid, timestamp, redact, markdown_table, word_count, regex_test, diff_lines).",
            "safe",
            Some(text_tools),
            object(
                json!({
                    "op":string_enum(&[
                        "base64_encode", "base64_decode", "url_encode", "url_decode",
                        "sha256", "uuid", "ulid", "timestamp_now", "timestamp_convert",
                        "redact", "markdown_table", "table_convert", "word_count", "regex_test",
                        "diff_lines", "xml_format", "xml_validate", "cron_parse"
                    ]),
                    "text":opt_text,
                    "secondary":opt_text
                }),
                &["op"],
            ),
            object(json!({"text":opt_string(MAX_FRAME_BYTES)}), &["text"]),
        ),
        host_entry(
            "text.open_tool",
            "oneboard_text_open_tool",
            "text.ui",
            "Open the text toolbox or a specific tool tab.",
            "confirm",
            Some(text_tools),
            object(json!({"tool":opt_string(64)}), &["tool"]),
            opened.clone(),
        ),
        host_entry(
            "text.capabilities",
            "oneboard_text_capabilities",
            "text.format",
            "List supported local text transformation operations and limits.",
            "safe",
            Some(text_tools),
            empty_in.clone(),
            object(
                json!({
                    "operations":{"type":"array","maxItems":50,"items":string(64)},
                    "maxInputBytes":{"type":"integer","minimum":1,"maximum":1048576}
                }),
                &["operations", "maxInputBytes"],
            ),
        ),
        host_entry(
            "text.qr",
            "oneboard_text_qr",
            "text.read",
            "Decode QR codes from a user-selected local image file without automatically opening URLs.",
            "confirm",
            Some(text_tools),
            object(json!({"path":path_str}), &["path"]),
            object(
                json!({"payloads":{"type":"array","maxItems":20,"items":string(2048)}}),
                &["payloads"],
            ),
        ),
        // --- todo (4) ---
        EntrySpec {
            action_id: "todo.create",
            name: "oneboard_todo_create",
            provider_id: todos,
            scope: "todo.write",
            description: "Create a task in the authorized collection.",
            risk: "confirm",
            required_plugin: Some(todos),
            write: true,
            min_provider_version: None,
            input_schema: object(
                json!({"text":text,"idempotencyKey":id}),
                &["text", "idempotencyKey"],
            ),
            output_schema: record.clone(),
        },
        EntrySpec {
            action_id: "todo.get",
            name: "oneboard_todo_get",
            provider_id: todos,
            scope: "todo.read",
            description: "Read one authorized task.",
            risk: "confirm",
            required_plugin: Some(todos),
            write: false,
            min_provider_version: None,
            input_schema: object(json!({"id":id}), &["id"]),
            output_schema: object(
                json!({"id":id,"completed":boolean,"revision":revision,"text":text}),
                &["id", "completed", "revision", "text"],
            ),
        },
        host_entry(
            "todo.list",
            "oneboard_todo_list",
            "todo.read",
            "List authorized tasks owned by this client.",
            "confirm",
            Some(todos),
            object(json!({"completed":boolean}), &[]),
            object(
                json!({"items":{"type":"array","maxItems":50,"items":object(
                    json!({"id":id,"text":text,"completed":boolean,"revision":revision}),
                    &["id", "text", "completed", "revision"],
                )}}),
                &["items"],
            ),
        ),
        EntrySpec {
            action_id: "todo.set_completed",
            name: "oneboard_todo_set_completed",
            provider_id: todos,
            scope: "todo.write",
            description: "Set the completion state at a known revision.",
            risk: "high",
            required_plugin: Some(todos),
            write: true,
            min_provider_version: None,
            input_schema: object(
                json!({"id":id,"completed":boolean,"expectedRevision":revision,"idempotencyKey":id}),
                &["id", "completed", "expectedRevision", "idempotencyKey"],
            ),
            output_schema: record,
        },
        EntrySpec {
            action_id: "todo.query",
            name: "oneboard_todo_query",
            provider_id: todos,
            scope: "todo.read",
            description: "Query authorized tasks with SQLite pushdown filtering, pagination, and summary counts.",
            risk: "confirm",
            required_plugin: Some(todos),
            write: false,
            min_provider_version: Some("1.0.6"),
            input_schema: object(
                json!({
                    "completed":boolean,
                    "dueBefore":string(64),
                    "dueAfter":string(64),
                    "limit":{"type":"integer","minimum":1,"maximum":50,"default":20},
                    "offset":{"type":"integer","minimum":0,"maximum":10000,"default":0}
                }),
                &[],
            ),
            output_schema: object(
                json!({
                    "items":{"type":"array","maxItems":50,"items":object(
                        json!({"id":id,"completed":boolean,"revision":revision,"text":opt_text,"priority":string(16),"dueDate":opt_string(64)}),
                        &["id", "completed", "revision"],
                    )},
                    "summary":object(
                        json!({
                            "activeCount":{"type":"integer","minimum":0,"maximum":1000000},
                            "completedCount":{"type":"integer","minimum":0,"maximum":1000000},
                            "overdueCount":{"type":"integer","minimum":0,"maximum":1000000}
                        }),
                        &["activeCount", "completedCount", "overdueCount"],
                    ),
                    "hasMore":boolean
                }),
                &["items", "summary", "hasMore"],
            ),
        },
        EntrySpec {
            action_id: "todo.update",
            name: "oneboard_todo_update",
            provider_id: todos,
            scope: "todo.write",
            description: "Update title, priority, or due date of an authorized task at a known revision.",
            risk: "high",
            required_plugin: Some(todos),
            write: true,
            min_provider_version: Some("1.0.6"),
            input_schema: object(
                json!({
                    "id":id,
                    "expectedRevision":revision,
                    "idempotencyKey":id,
                    "text":text,
                    "priority":string_enum(&["high", "medium", "low"]),
                    "dueDate":opt_string(64)
                }),
                &["id", "expectedRevision", "idempotencyKey"],
            ),
            output_schema: object(
                json!({"id":id,"completed":boolean,"revision":revision,"priority":string(16),"dueDate":opt_string(64)}),
                &["id", "completed", "revision"],
            ),
        },
        EntrySpec {
            action_id: "todo.reminder_preview",
            name: "oneboard_todo_reminder_preview",
            provider_id: todos,
            scope: "todo.read",
            description: "Preview Apple Reminders sync impact for an authorized task.",
            risk: "confirm",
            required_plugin: Some(todos),
            write: false,
            min_provider_version: Some("1.0.6"),
            input_schema: object(json!({"id":id}), &["id"]),
            output_schema: object(
                json!({"id":id,"revision":revision,"syncEnabled":boolean,"hasLinkedReminder":boolean}),
                &["id", "revision", "syncEnabled", "hasLinkedReminder"],
            ),
        },
        // --- calendar (2 host + 2 signed weather) ---
        host_entry(
            "calendar.info",
            "oneboard_calendar_info",
            "calendar.read",
            "Read date, weekday, ISO week, and lunar/calendar metadata.",
            "safe",
            Some("com.oneboard.plugin.calendar"),
            object(json!({"date":opt_string(32)}), &[]),
            object(
                json!({"date":string(32),"weekday":string(32),"weekOfYear":{"type":"integer","minimum":1,"maximum":53},"lunar":opt_string(64)}),
                &["date", "weekday", "weekOfYear"],
            ),
        ),
        host_entry(
            "calendar.open",
            "oneboard_calendar_open",
            "calendar.ui",
            "Open the calendar and schedule panel.",
            "confirm",
            Some("com.oneboard.plugin.calendar"),
            empty_in.clone(),
            opened.clone(),
        ),
        EntrySpec {
            action_id: "weather.places",
            name: "oneboard_weather_places",
            provider_id: "com.oneboard.plugin.calendar",
            scope: "weather.places",
            description: "Search weather cities by name without returning coordinates.",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.calendar"),
            write: false,
            min_provider_version: None,
            input_schema: object(
                json!({
                    "query":string(128),
                    "region":string(128),
                    "limit":{"type":"integer","minimum":1,"maximum":10,"default":5}
                }),
                &["query"],
            ),
            output_schema: object(
                json!({
                    "places":{"type":"array","maxItems":10,"items":object(
                        json!({
                            "cityRef":string(128),
                            "name":string(128),
                            "region":string(128),
                            "country":string(64),
                            "zone":string(64)
                        }),
                        &["cityRef", "name", "zone"],
                    )}
                }),
                &["places"],
            ),
        },
        EntrySpec {
            action_id: "weather.forecast",
            name: "oneboard_weather_forecast",
            provider_id: "com.oneboard.plugin.calendar",
            scope: "weather.read",
            description: "Read daily and optional hourly weather forecast for a city without changing settings or exposing coordinates.",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.calendar"),
            write: false,
            min_provider_version: None,
            input_schema: object(
                json!({
                    "cityRef":string(128),
                    "day":string_enum(&["today", "tomorrow"]),
                    "start":string(10),
                    "days":{"type":"integer","minimum":1,"maximum":7,"default":1},
                    "hourly":{"type":"boolean","default":false},
                    "allowLocation":{"type":"boolean","default":false},
                    "allowStale":{"type":"boolean","default":false},
                    "cacheOnly":{"type":"boolean","default":false}
                }),
                &[],
            ),
            output_schema: object(
                json!({
                    "city":string(128),
                    "zone":string(64),
                    "source":string(64),
                    "fetchedAt":string(64),
                    "stale":boolean,
                    "days":{"type":"array","maxItems":7,"items":object(
                        json!({
                            "date":string(10),
                            "condition":string(64),
                            "lowC":{"type":"integer","minimum":-100,"maximum":100},
                            "highC":{"type":"integer","minimum":-100,"maximum":100},
                            "precipProbabilityMaxPct":{"type":"integer","minimum":0,"maximum":100},
                            "precipTenthsMm":{"type":"integer","minimum":0,"maximum":100000},
                            "precipMissing":boolean,
                            "hours":{"type":"array","maxItems":24,"items":object(
                                json!({
                                    "time":string(16),
                                    "condition":string(64),
                                    "tempC":{"type":"integer","minimum":-100,"maximum":100},
                                    "precipProbabilityPct":{"type":"integer","minimum":0,"maximum":100},
                                    "night":boolean
                                }),
                                &["time", "condition", "tempC", "night"],
                            )}
                        }),
                        &["date", "condition", "lowC", "highC"],
                    )}
                }),
                &["city", "zone", "source", "fetchedAt", "stale", "days"],
            ),
        },
        EntrySpec {
            action_id: "calendar.holidays",
            name: "oneboard_calendar_holidays",
            provider_id: "com.oneboard.plugin.calendar",
            scope: "calendar.read",
            description: "Read verified official holidays and makeup workdays for a year.",
            risk: "safe",
            required_plugin: Some("com.oneboard.plugin.calendar"),
            write: false,
            min_provider_version: Some("1.0.12"),
            input_schema: object(
                json!({"year":{"type":"integer","minimum":2020,"maximum":2035},"region":string_enum(&["CN"])}),
                &["year"],
            ),
            output_schema: object(
                json!({
                    "year":{"type":"integer","minimum":2020,"maximum":2035},
                    "region":string(8),
                    "revision":{"type":"integer","minimum":0,"maximum":1000000},
                    "days":{"type":"array","maxItems":200,"items":object(
                        json!({"date":string(10),"name":string(64),"type":string(32),"isMakeupWorkday":boolean}),
                        &["date", "name", "type", "isMakeupWorkday"],
                    )}
                }),
                &["year", "region", "revision", "days"],
            ),
        },
        EntrySpec {
            action_id: "calendar.countdowns",
            name: "oneboard_calendar_countdowns",
            provider_id: "com.oneboard.plugin.calendar",
            scope: "calendar.read",
            description: "Read configured calendar countdowns within an optional date range.",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.calendar"),
            write: false,
            min_provider_version: Some("1.0.12"),
            input_schema: object(json!({"start":string(10),"end":string(10)}), &[]),
            output_schema: object(
                json!({
                    "items":{"type":"array","maxItems":100,"items":object(
                        json!({
                            "id":id,
                            "title":string(128),
                            "date":string(10),
                            "daysRemaining":{"type":"integer","minimum":-36500,"maximum":36500}
                        }),
                        &["id", "title", "date", "daysRemaining"],
                    )}
                }),
                &["items"],
            ),
        },
        EntrySpec {
            action_id: "calendar.events",
            name: "oneboard_calendar_events",
            provider_id: "com.oneboard.plugin.calendar",
            scope: "calendar.events",
            description: "Read authorized EventKit calendar events in a date range (birthdays hidden by default).",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.calendar"),
            write: false,
            min_provider_version: Some("1.0.12"),
            input_schema: object(
                json!({
                    "start":string(10),
                    "end":string(10),
                    "includeBirthdays":{"type":"boolean","default":false},
                    "limit":{"type":"integer","minimum":1,"maximum":50,"default":20},
                    "offset":{"type":"integer","minimum":0,"maximum":1000,"default":0}
                }),
                &["start", "end"],
            ),
            output_schema: object(
                json!({
                    "events":{"type":"array","maxItems":50,"items":object(
                        json!({
                            "eventRef":id,
                            "title":string(200),
                            "start":string(64),
                            "end":string(64),
                            "isAllDay":boolean,
                            "isBirthday":boolean,
                            "isRecurring":boolean,
                            "calendarTitle":string(128)
                        }),
                        &["eventRef", "title", "start", "end", "isAllDay", "isBirthday", "isRecurring", "calendarTitle"],
                    )},
                    "hasMore":boolean
                }),
                &["events", "hasMore"],
            ),
        },
        EntrySpec {
            action_id: "calendar.create_all_day",
            name: "oneboard_calendar_create_all_day",
            provider_id: "com.oneboard.plugin.calendar",
            scope: "calendar.write",
            description: "Create an idempotent all-day event in EventKit when authorized.",
            risk: "high",
            required_plugin: Some("com.oneboard.plugin.calendar"),
            write: true,
            min_provider_version: Some("1.0.12"),
            input_schema: object(
                json!({"title":string(200),"date":string(10),"idempotencyKey":id}),
                &["title", "date", "idempotencyKey"],
            ),
            output_schema: object(
                json!({"eventRef":id,"title":string(200),"date":string(10),"created":boolean}),
                &["eventRef", "title", "date", "created"],
            ),
        },
        // --- clipboard (5) ---
        host_entry(
            "clipboard.search",
            "oneboard_clipboard_search",
            "clipboard.read",
            "Search sanitized clipboard history metadata without reading passwords.",
            "confirm",
            Some("com.oneboard.plugin.clipboard"),
            object(
                json!({"query":opt_string(256),"limit":{"type":"integer","minimum":1,"maximum":20,"default":10}}),
                &[],
            ),
            object(
                json!({"items":{"type":"array","maxItems":20,"items":string(256)},"note":opt_string(256)}),
                &["items"],
            ),
        ),
        host_entry(
            "clipboard.open",
            "oneboard_clipboard_open",
            "clipboard.ui",
            "Open the clipboard browser window.",
            "confirm",
            Some("com.oneboard.plugin.clipboard"),
            empty_in.clone(),
            opened.clone(),
        ),
        EntrySpec {
            action_id: "clipboard.items",
            name: "oneboard_clipboard_items",
            provider_id: "com.oneboard.plugin.clipboard",
            scope: "clipboard.read",
            description: "List sanitized clipboard metadata with opaque subject-bound itemRef tokens (no raw text or passwords).",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.clipboard"),
            write: false,
            min_provider_version: Some("1.0.12"),
            input_schema: object(
                json!({
                    "query":opt_string(256),
                    "limit":{"type":"integer","minimum":1,"maximum":30,"default":10},
                    "offset":{"type":"integer","minimum":0,"maximum":500,"default":0}
                }),
                &[],
            ),
            output_schema: object(
                json!({
                    "items":{"type":"array","maxItems":30,"items":object(
                        json!({
                            "itemRef":id,
                            "contentType":string(32),
                            "createdAt":string(64),
                            "isPinned":boolean,
                            "textLength":{"type":"integer","minimum":0,"maximum":10000000},
                            "ocrLength":{"type":"integer","minimum":0,"maximum":10000000}
                        }),
                        &["itemRef", "contentType", "createdAt", "isPinned", "textLength", "ocrLength"],
                    )},
                    "hasMore":boolean
                }),
                &["items", "hasMore"],
            ),
        },
        EntrySpec {
            action_id: "clipboard.copy",
            name: "oneboard_clipboard_copy",
            provider_id: "com.oneboard.plugin.clipboard",
            scope: "clipboard.write",
            description: "Copy an authorized clipboard item back to the system pasteboard using its itemRef.",
            risk: "high",
            required_plugin: Some("com.oneboard.plugin.clipboard"),
            write: true,
            min_provider_version: Some("1.0.12"),
            input_schema: object(json!({"itemRef":id}), &["itemRef"]),
            output_schema: object(json!({"copied":boolean,"itemRef":id}), &["copied", "itemRef"]),
        },
        EntrySpec {
            action_id: "clipboard.pin",
            name: "oneboard_clipboard_pin",
            provider_id: "com.oneboard.plugin.clipboard",
            scope: "clipboard.write",
            description: "Set the pinned state of an authorized clipboard item using its itemRef.",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.clipboard"),
            write: true,
            min_provider_version: Some("1.0.12"),
            input_schema: object(json!({"itemRef":id,"pinned":boolean}), &["itemRef", "pinned"]),
            output_schema: object(json!({"itemRef":id,"isPinned":boolean}), &["itemRef", "isPinned"]),
        },
        // --- screenshot (3) ---
        host_entry(
            "screenshot.ocr",
            "oneboard_screenshot_ocr",
            "screenshot.read",
            "Run local Vision OCR on a user-selected image file path.",
            "confirm",
            Some("com.oneboard.plugin.screenshot"),
            object(json!({"path":path_str}), &["path"]),
            object(json!({"text":opt_string(MAX_TEXT_BYTES)}), &["text"]),
        ),
        host_entry(
            "screenshot.capture",
            "oneboard_screenshot_capture",
            "screenshot.capture",
            "Launch an interactive screenshot or recording mode.",
            "high",
            Some("com.oneboard.plugin.screenshot"),
            object(
                json!({"mode":string_enum(&["area", "window", "fullscreen", "long", "ocr", "recording"])}),
                &["mode"],
            ),
            opened.clone(),
        ),
        host_entry(
            "screenshot.translate",
            "oneboard_screenshot_translate",
            "screenshot.ui",
            "Open the screenshot translation panel.",
            "confirm",
            Some("com.oneboard.plugin.screenshot"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "screenshot.begin",
            "oneboard_screenshot_begin",
            "screenshot.capture",
            "Begin an interactive screenshot session and return a waitingForUser sessionRef (excludes recording).",
            "high",
            Some("com.oneboard.plugin.screenshot"),
            object(
                json!({"mode":string_enum(&["area", "window", "fullscreen", "long", "ocr"])}),
                &["mode"],
            ),
            object(
                json!({"sessionRef":id,"mode":string(32),"state":string_enum(&["waitingForUser"])}),
                &["sessionRef", "mode", "state"],
            ),
        ),
        host_entry(
            "screenshot.result",
            "oneboard_screenshot_result",
            "screenshot.read",
            "Read the state of an interactive screenshot session without claiming artifacts exist prematurely.",
            "confirm",
            Some("com.oneboard.plugin.screenshot"),
            object(json!({"sessionRef":id}), &["sessionRef"]),
            object(
                json!({
                    "jobRef":id,
                    "kind":string(64),
                    "state":string_enum(&["queued", "running", "waitingForUser", "succeeded", "failed", "cancelled", "expired"]),
                    "progress":{"type":"integer","minimum":0,"maximum":100},
                    "message":opt_string(256)
                }),
                &["jobRef", "kind", "state", "progress", "message"],
            ),
        ),
        host_entry(
            "screenshot.history",
            "oneboard_screenshot_history",
            "screenshot.read",
            "Read screenshot history metadata (dimensions, timestamp, mediaType) without raw images or paths.",
            "confirm",
            Some("com.oneboard.plugin.screenshot"),
            object(
                json!({"limit":{"type":"integer","minimum":1,"maximum":50,"default":20}}),
                &[],
            ),
            object(
                json!({
                    "items":{"type":"array","maxItems":50,"items":object(
                        json!({
                            "id":id,
                            "createdAt":string(64),
                            "width":{"type":"integer","minimum":0,"maximum":50000},
                            "height":{"type":"integer","minimum":0,"maximum":50000},
                            "isLongScreenshot":boolean,
                            "mediaType":string(32),
                            "hasAnnotations":boolean
                        }),
                        &["id", "createdAt", "width", "height", "isLongScreenshot", "mediaType", "hasAnnotations"],
                    )},
                    "status":string_enum(&["ready", "uninitialized", "error"])
                }),
                &["items", "status"],
            ),
        ),
        host_entry(
            "screenshot.edit",
            "oneboard_screenshot_edit",
            "screenshot.ui",
            "Open the annotation editor for a user-selected local image file.",
            "confirm",
            Some("com.oneboard.plugin.screenshot"),
            object(json!({"path":path_str}), &["path"]),
            opened.clone(),
        ),
        host_entry(
            "screenshot.translate_preview",
            "oneboard_screenshot_translate_preview",
            "screenshot.ui",
            "Open local translation preview for a user-selected image file without silently sending externally.",
            "confirm",
            Some("com.oneboard.plugin.screenshot"),
            object(json!({"path":path_str}), &["path"]),
            opened.clone(),
        ),
        // --- file-processing (2) ---
        host_entry(
            "file.archive_list",
            "oneboard_file_archive_list",
            "files.read",
            "List top-level metadata or entries of a local directory/archive path.",
            "confirm",
            Some("com.oneboard.plugin.file-processing"),
            object(json!({"path":path_str}), &["path"]),
            object(
                json!({"entries":{"type":"array","maxItems":100,"items":string(512)}}),
                &["entries"],
            ),
        ),
        host_entry(
            "file.process_open",
            "oneboard_file_process_open",
            "files.ui",
            "Open the file processing workspace.",
            "confirm",
            Some("com.oneboard.plugin.file-processing"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "file.operations",
            "oneboard_file_operations",
            "files.read",
            "List supported local file processing operations and formats.",
            "safe",
            Some("com.oneboard.plugin.file-processing"),
            empty_in.clone(),
            object(
                json!({
                    "operations":{"type":"array","maxItems":20,"items":string(64)},
                    "archiveFormats":{"type":"array","maxItems":20,"items":string(16)}
                }),
                &["operations", "archiveFormats"],
            ),
        ),
        host_entry(
            "file.plan",
            "oneboard_file_plan",
            "files.read",
            "Validate a non-destructive file operation plan and issue a subject-bound planRef.",
            "confirm",
            Some("com.oneboard.plugin.file-processing"),
            object(
                json!({
                    "op":string_enum(&["pack_zip", "copy_rename"]),
                    "paths":{"type":"array","maxItems":20,"items":path_str},
                    "outputName":string(128)
                }),
                &["op", "paths", "outputName"],
            ),
            object(
                json!({
                    "planRef":id,
                    "op":string(32),
                    "inputCount":{"type":"integer","minimum":1,"maximum":20},
                    "outputName":string(128),
                    "conflict":boolean
                }),
                &["planRef", "op", "inputCount", "outputName", "conflict"],
            ),
        ),
        host_write_entry(
            "file.run",
            "oneboard_file_run",
            "files.write",
            "Execute a validated non-destructive file plan into an isolated output directory and return a jobRef.",
            "high",
            Some("com.oneboard.plugin.file-processing"),
            object(json!({"planRef":id}), &["planRef"]),
            object(
                json!({
                    "jobRef":id,
                    "state":string_enum(&["queued", "running", "succeeded", "failed"]),
                    "outputFile":opt_string(256)
                }),
                &["jobRef", "state"],
            ),
        ),
        // --- file-staging (7) ---
        host_entry(
            "staging.open",
            "oneboard_staging_open",
            "staging.ui",
            "Open the file staging shelf (optionally staging local file paths).",
            "confirm",
            Some("com.oneboard.plugin.file-staging"),
            object(
                json!({"paths":{"type":"array","maxItems":20,"items":path_str}}),
                &[],
            ),
            opened.clone(),
        ),
        host_write_entry(
            "staging.add",
            "oneboard_staging_add",
            "staging.write",
            "Stage local files on the shelf and report per-item added/duplicate/failed status.",
            "confirm",
            Some("com.oneboard.plugin.file-staging"),
            object(
                json!({"paths":{"type":"array","maxItems":20,"items":path_str}}),
                &["paths"],
            ),
            object(
                json!({
                    "results":{"type":"array","maxItems":20,"items":object(
                        json!({"path":string(256),"status":string_enum(&["added", "duplicate", "failed"])}),
                        &["path", "status"],
                    )}
                }),
                &["results"],
            ),
        ),
        EntrySpec {
            action_id: "staging.list",
            name: "oneboard_staging_list",
            provider_id: "com.oneboard.plugin.file-staging",
            scope: "staging.read",
            description: "List currently staged files with opaque subject-bound stageRef tokens.",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.file-staging"),
            write: false,
            min_provider_version: Some("1.0.13"),
            input_schema: object(
                json!({
                    "limit":{"type":"integer","minimum":1,"maximum":50,"default":20},
                    "offset":{"type":"integer","minimum":0,"maximum":500,"default":0}
                }),
                &[],
            ),
            output_schema: object(
                json!({
                    "items":{"type":"array","maxItems":50,"items":object(
                        json!({
                            "stageRef":id,
                            "name":string(256),
                            "sizeBytes":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                            "order":{"type":"integer","minimum":0,"maximum":10000}
                        }),
                        &["stageRef", "name", "sizeBytes", "order"],
                    )},
                    "hasMore":boolean
                }),
                &["items", "hasMore"],
            ),
        },
        EntrySpec {
            action_id: "staging.remove",
            name: "oneboard_staging_remove",
            provider_id: "com.oneboard.plugin.file-staging",
            scope: "staging.write",
            description: "Remove staged files from the shelf by stageRef without deleting original files on disk.",
            risk: "confirm",
            required_plugin: Some("com.oneboard.plugin.file-staging"),
            write: true,
            min_provider_version: Some("1.0.13"),
            input_schema: object(
                json!({"stageRefs":{"type":"array","maxItems":20,"items":id}}),
                &["stageRefs"],
            ),
            output_schema: object(
                json!({
                    "removed":{"type":"array","maxItems":20,"items":id},
                    "notFound":{"type":"array","maxItems":20,"items":id}
                }),
                &["removed", "notFound"],
            ),
        },
        EntrySpec {
            action_id: "transfer.prepare",
            name: "oneboard_transfer_prepare",
            provider_id: "com.oneboard.plugin.file-staging",
            scope: "staging.network",
            description: "Open LAN transfer device picker with validated local file paths without auto-sending.",
            risk: "high",
            required_plugin: Some("com.oneboard.plugin.file-staging"),
            write: false,
            min_provider_version: Some("1.0.13"),
            input_schema: object(
                json!({"paths":{"type":"array","maxItems":20,"items":path_str}}),
                &["paths"],
            ),
            output_schema: object(
                json!({"prepared":boolean,"fileCount":{"type":"integer","minimum":0,"maximum":20}}),
                &["prepared", "fileCount"],
            ),
        },
        host_entry(
            "transfer.open",
            "oneboard_transfer_open",
            "staging.network",
            "Open LAN file transfer (QR drop) window.",
            "high",
            Some("com.oneboard.plugin.file-staging"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "transfer.status",
            "oneboard_transfer_status",
            "staging.read",
            "Read LAN file transfer plugin state without exposing network identifiers or tokens.",
            "safe",
            Some("com.oneboard.plugin.file-staging"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        // --- finder-enhancements (1) ---
        host_entry(
            "finder.status",
            "oneboard_finder_status",
            "finder.read",
            "Read Finder enhancements plugin status.",
            "safe",
            Some("com.oneboard.plugin.finder-enhancements"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        host_entry(
            "finder.state",
            "oneboard_finder_state",
            "finder.read",
            "Read Finder enhancements extension registration and plugin state.",
            "safe",
            Some("com.oneboard.plugin.finder-enhancements"),
            empty_in.clone(),
            object(
                json!({"pluginEnabled":boolean,"extensionRegistered":boolean}),
                &["pluginEnabled", "extensionRegistered"],
            ),
        ),
        host_entry(
            "finder.templates",
            "oneboard_finder_templates",
            "finder.read",
            "List supported Finder new-file template identifiers and titles.",
            "safe",
            Some("com.oneboard.plugin.finder-enhancements"),
            empty_in.clone(),
            object(
                json!({
                    "templates":{"type":"array","maxItems":50,"items":object(
                        json!({"id":string(32),"title":string(64)}),
                        &["id", "title"],
                    )}
                }),
                &["templates"],
            ),
        ),
        host_entry(
            "finder.preview",
            "oneboard_finder_preview",
            "finder.read",
            "Preview one of the 8 Finder context menu actions on explicit user-selected paths without side effects.",
            "confirm",
            Some("com.oneboard.plugin.finder-enhancements"),
            object(
                json!({
                    "action":string_enum(&["terminal", "copyPath", "newFile", "ocr", "pack", "extract", "archivePreview", "knowledgeBase"]),
                    "paths":{"type":"array","maxItems":20,"items":path_str}
                }),
                &["action", "paths"],
            ),
            object(
                json!({"action":string(32),"validCount":{"type":"integer","minimum":0,"maximum":20},"invalidCount":{"type":"integer","minimum":0,"maximum":20},"summary":string(256)}),
                &["action", "validCount", "invalidCount", "summary"],
            ),
        ),
        // --- launcher (2) ---
        host_entry(
            "launcher.search",
            "oneboard_launcher_search",
            "launcher.read",
            "Search installed applications by name.",
            "safe",
            Some("com.oneboard.plugin.launcher"),
            object(
                json!({"query":string(128),"limit":{"type":"integer","minimum":1,"maximum":30,"default":15}}),
                &["query"],
            ),
            object(
                json!({"results":{"type":"array","maxItems":30,"items":object(
                    json!({"name":string(256),"bundleID":opt_string(256)}),
                    &["name"],
                )}}),
                &["results"],
            ),
        ),
        host_entry(
            "launcher.open",
            "oneboard_launcher_open",
            "launcher.ui",
            "Open quick command palette or launchpad.",
            "confirm",
            Some("com.oneboard.plugin.launcher"),
            object(
                json!({"mode":string_enum(&["palette", "launchpad"])}),
                &["mode"],
            ),
            opened.clone(),
        ),
        host_entry(
            "launcher.commands",
            "oneboard_launcher_commands",
            "launcher.read",
            "Search unified application index with opaque subject-bound commandRef tokens.",
            "safe",
            Some("com.oneboard.plugin.launcher"),
            object(
                json!({"query":opt_string(128),"limit":{"type":"integer","minimum":1,"maximum":30,"default":15}}),
                &[],
            ),
            object(
                json!({
                    "commands":{"type":"array","maxItems":30,"items":object(
                        json!({"commandRef":id,"title":string(256),"kind":string(32),"provider":string(64)}),
                        &["commandRef", "title", "kind", "provider"],
                    )},
                    "hasMore":boolean
                }),
                &["commands", "hasMore"],
            ),
        ),
        host_entry(
            "launcher.reveal",
            "oneboard_launcher_reveal",
            "launcher.ui",
            "Reveal a command palette candidate using its commandRef without executing arbitrary scripts.",
            "confirm",
            Some("com.oneboard.plugin.launcher"),
            object(json!({"commandRef":id}), &["commandRef"]),
            object(json!({"revealed":boolean,"title":string(256)}), &["revealed", "title"]),
        ),
        host_entry(
            "launcher.layout",
            "oneboard_launcher_layout",
            "launcher.read",
            "Read Launchpad layout summary without modifying icon arrangement.",
            "safe",
            Some("com.oneboard.plugin.launcher"),
            empty_in.clone(),
            object(
                json!({"available":boolean,"pageCount":{"type":"integer","minimum":0,"maximum":100},"itemCount":{"type":"integer","minimum":0,"maximum":5000}}),
                &["available", "pageCount", "itemCount"],
            ),
        ),
        // --- local-intelligence (2) ---
        host_entry(
            "knowledge.search",
            "oneboard_knowledge_search",
            "knowledge.read",
            "Query local knowledge base status/matches.",
            "confirm",
            Some("com.oneboard.plugin.local-intelligence"),
            object(
                json!({"query":string(256),"limit":{"type":"integer","minimum":1,"maximum":20,"default":10}}),
                &["query"],
            ),
            object(
                json!({"items":{"type":"array","maxItems":20,"items":string(512)},"note":opt_string(256)}),
                &["items"],
            ),
        ),
        host_entry(
            "knowledge.open",
            "oneboard_knowledge_open",
            "knowledge.ui",
            "Open the local knowledge base window.",
            "confirm",
            Some("com.oneboard.plugin.local-intelligence"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "knowledge.index_status",
            "oneboard_knowledge_index_status",
            "knowledge.read",
            "Read local knowledge base fact and indexed file counts without reading screen memory frames.",
            "safe",
            Some("com.oneboard.plugin.local-intelligence"),
            empty_in.clone(),
            object(
                json!({
                    "factCount":{"type":"integer","minimum":0,"maximum":10000000},
                    "indexedFileCount":{"type":"integer","minimum":0,"maximum":10000000},
                    "databaseAvailable":boolean,
                    "status":string_enum(&["ready", "uninitialized", "error"])
                }),
                &["factCount", "indexedFileCount", "databaseAvailable", "status"],
            ),
        ),
        host_entry(
            "knowledge.files",
            "oneboard_knowledge_files",
            "knowledge.read",
            "Search indexed knowledge files only (sourceType=1), strictly isolated from screen memory.",
            "confirm",
            Some("com.oneboard.plugin.local-intelligence"),
            object(
                json!({"query":string(256),"limit":{"type":"integer","minimum":1,"maximum":30,"default":10}}),
                &["query"],
            ),
            object(
                json!({
                    "files":{"type":"array","maxItems":30,"items":object(
                        json!({"title":string(256),"pathName":string(256),"snippet":opt_string(320)}),
                        &["title", "pathName"],
                    )},
                    "status":string_enum(&["ready", "uninitialized", "error"])
                }),
                &["files", "status"],
            ),
        ),
        host_entry(
            "knowledge.index_preview",
            "oneboard_knowledge_index_preview",
            "knowledge.ui",
            "Open the local knowledge files approval view without silently indexing files.",
            "confirm",
            Some("com.oneboard.plugin.local-intelligence"),
            object(json!({"paths":{"type":"array","maxItems":20,"items":path_str}}), &[]),
            opened.clone(),
        ),
        // --- screen-memory (2) ---
        host_entry(
            "screen_memory.status",
            "oneboard_screen_memory_status",
            "memory.read",
            "Read screen memory plugin status without capturing screens.",
            "safe",
            Some("com.oneboard.plugin.screen-memory"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        host_entry(
            "screen_memory.state",
            "oneboard_screen_memory_state",
            "memory.read",
            "Read screen memory running/paused/permission state without reading frames or triggering capture.",
            "safe",
            Some("com.oneboard.plugin.screen-memory"),
            empty_in.clone(),
            object(
                json!({
                    "pluginEnabled":boolean,
                    "captureAuthorized":boolean,
                    "searchAllowed":boolean,
                    "reason":string(128)
                }),
                &["pluginEnabled", "captureAuthorized", "searchAllowed", "reason"],
            ),
        ),
        host_entry(
            "screen_memory.open",
            "oneboard_screen_memory_open",
            "memory.ui",
            "Open the screen memory recall window.",
            "confirm",
            Some("com.oneboard.plugin.screen-memory"),
            empty_in.clone(),
            opened.clone(),
        ),
        // --- ai-hub (2) ---
        host_entry(
            "ai.status",
            "oneboard_ai_status",
            "ai.read",
            "Read AI hub plugin status without exposing credentials.",
            "safe",
            Some("com.oneboard.plugin.ai-hub"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        host_entry(
            "ai.open",
            "oneboard_ai_open",
            "ai.ui",
            "Open AI hub models or accounts settings.",
            "confirm",
            Some("com.oneboard.plugin.ai-hub"),
            object(
                json!({"section":string_enum(&["models", "accounts"])}),
                &["section"],
            ),
            opened.clone(),
        ),
        host_entry(
            "ai.models",
            "oneboard_ai_models",
            "ai.read",
            "List whitelisted visible AI model names and groups without exposing credentials, endpoints, or account IDs.",
            "confirm",
            Some("com.oneboard.plugin.ai-hub"),
            object(json!({"limit":{"type":"integer","minimum":1,"maximum":50,"default":20}}), &[]),
            object(
                json!({
                    "models":{"type":"array","maxItems":50,"items":object(
                        json!({"name":string(128),"group":string(128)}),
                        &["name", "group"],
                    )}
                }),
                &["models"],
            ),
        ),
        host_entry(
            "ai.quota",
            "oneboard_ai_quota",
            "ai.read",
            "Read cached AI quota summary without triggering login, network calls, or exposing account IDs.",
            "confirm",
            Some("com.oneboard.plugin.ai-hub"),
            empty_in.clone(),
            object(
                json!({
                    "available":boolean,
                    "updatedAt":opt_string(64),
                    "stale":boolean,
                    "items":{"type":"array","maxItems":20,"items":object(
                        json!({"label":string(64),"percent":{"type":"integer","minimum":0,"maximum":100},"period":opt_string(32)}),
                        &["label", "percent"],
                    )}
                }),
                &["available", "stale", "items"],
            ),
        ),
        host_entry(
            "ai.proxy_state",
            "oneboard_ai_proxy_state",
            "ai.read",
            "Read non-sensitive AI proxy enabled state without exposing ports, endpoints, or keys.",
            "safe",
            Some("com.oneboard.plugin.ai-hub"),
            empty_in.clone(),
            object(json!({"pluginEnabled":boolean,"status":string(64)}), &["pluginEnabled", "status"]),
        ),
        // --- system-status (2) ---
        host_entry(
            "system.status",
            "oneboard_system_status",
            "system.read",
            "Read Mac system resource summary (CPU count, memory, uptime, disk).",
            "safe",
            Some("com.oneboard.plugin.system-status"),
            empty_in.clone(),
            object(
                json!({
                    "cpuCount":{"type":"integer","minimum":1,"maximum":1024},
                    "memoryGB":{"type":"integer","minimum":1,"maximum":4096},
                    "uptimeMinutes":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "diskFreeGB":{"type":"integer","minimum":0,"maximum":1000000}
                }),
                &["cpuCount", "memoryGB", "uptimeMinutes", "diskFreeGB"],
            ),
        ),
        host_entry(
            "system.metrics",
            "oneboard_system_metrics",
            "system.read",
            "Read one-shot system metrics snapshot (CPU, memory, disk, uptime) without network IPs, ports, or process lists.",
            "safe",
            Some("com.oneboard.plugin.system-status"),
            object(
                json!({"groups":{"type":"array","maxItems":5,"items":string_enum(&["cpu", "memory", "disk", "uptime", "battery"])}}),
                &[],
            ),
            object(
                json!({
                    "sampledAt":string(64),
                    "cpuCount":{"type":"integer","minimum":1,"maximum":1024},
                    "memoryTotalGB":{"type":"integer","minimum":1,"maximum":4096},
                    "diskFreeGB":{"type":"integer","minimum":0,"maximum":1000000},
                    "uptimeMinutes":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "hasBattery":boolean,
                    "batteryPct":{"type":"integer","minimum":0,"maximum":100}
                }),
                &["sampledAt", "cpuCount", "memoryTotalGB", "diskFreeGB", "uptimeMinutes", "hasBattery"],
            ),
        ),
        host_entry(
            "system.panel",
            "oneboard_system_panel",
            "system.ui",
            "Open the Mac system status panel.",
            "confirm",
            Some("com.oneboard.plugin.system-status"),
            empty_in.clone(),
            opened.clone(),
        ),
        // --- theme-studio (2) ---
        host_entry(
            "theme.list",
            "oneboard_theme_list",
            "theme.read",
            "List available built-in appearance modes and theme studio status.",
            "safe",
            Some("com.oneboard.plugin.theme-studio"),
            empty_in.clone(),
            object(
                json!({"themes":{"type":"array","maxItems":50,"items":string(128)}}),
                &["themes"],
            ),
        ),
        host_entry(
            "theme.open",
            "oneboard_theme_open",
            "theme.ui",
            "Open appearance and theme studio settings.",
            "confirm",
            Some("com.oneboard.plugin.theme-studio"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "theme.catalog",
            "oneboard_theme_catalog",
            "theme.read",
            "List installed themes and the active theme ID/revision (distinct from system light/dark mode).",
            "safe",
            Some("com.oneboard.plugin.theme-studio"),
            empty_in.clone(),
            object(
                json!({
                    "activeThemeID":string(128),
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "themes":{"type":"array","maxItems":100,"items":object(
                        json!({"id":string(128),"name":string(128),"isBuiltin":boolean}),
                        &["id", "name", "isBuiltin"],
                    )}
                }),
                &["activeThemeID", "revision", "themes"],
            ),
        ),
        host_entry(
            "theme.preview",
            "oneboard_theme_preview",
            "theme.ui",
            "Start or cancel a temporary non-persistent theme draft preview.",
            "confirm",
            Some("com.oneboard.plugin.theme-studio"),
            object(json!({"themeID":string(128),"cancel":{"type":"boolean","default":false}}), &["themeID"]),
            object(json!({"previewing":boolean,"themeID":string(128)}), &["previewing", "themeID"]),
        ),
        host_write_entry(
            "theme.apply",
            "oneboard_theme_apply",
            "theme.write",
            "Apply an installed theme at the expected revision and read back the active theme.",
            "confirm",
            Some("com.oneboard.plugin.theme-studio"),
            object(json!({"themeID":string(128),"expectedRevision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}}), &["themeID", "expectedRevision"]),
            object(json!({"activeThemeID":string(128),"revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}}), &["activeThemeID", "revision"]),
        ),
        host_entry(
            "theme.validate",
            "oneboard_theme_validate",
            "theme.read",
            "Validate a local .css or .json theme file without modifying the active theme.",
            "safe",
            Some("com.oneboard.plugin.theme-studio"),
            object(json!({"path":path_str}), &["path"]),
            object(
                json!({
                    "valid":boolean,
                    "format":string(16),
                    "diagnostics":{"type":"array","maxItems":50,"items":string(256)},
                    "warnings":{"type":"array","maxItems":50,"items":string(256)}
                }),
                &["valid", "format", "diagnostics"],
            ),
        ),
        host_entry(
            "theme.get",
            "oneboard_theme_get",
            "theme.read",
            "Read the active or specified theme's theme.json, style.css, revision, and asset file lists.",
            "safe",
            Some("com.oneboard.plugin.theme-studio"),
            object(json!({"themeID":string(128)}), &[]),
            object(
                json!({
                    "id":string(128),
                    "name":string(128),
                    "isBuiltin":boolean,
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "isDraft":boolean,
                    "themeJSON":string(262144),
                    "styleCSS":string(262144),
                    "assets":{"type":"array","maxItems":200,"items":string(256)},
                    "icons":{"type":"array","maxItems":200,"items":string(256)}
                }),
                &["id", "name", "isBuiltin", "revision", "isDraft", "themeJSON", "styleCSS", "assets", "icons"],
            ),
        ),
        host_entry(
            "theme.schema",
            "oneboard_theme_schema",
            "theme.read",
            "Describe theme schema v2, iconTargets, element roles, page IDs, sample installed fonts, and guardrails.",
            "safe",
            Some("com.oneboard.plugin.theme-studio"),
            empty_in.clone(),
            object(
                json!({
                    "schemaVersion":{"type":"integer","minimum":1,"maximum":10},
                    "iconTargets":{"type":"array","maxItems":128,"items":object(
                        json!({"id":string(128),"title":string(128),"category":string(32)}),
                        &["id", "title", "category"],
                    )},
                    "roles":{"type":"array","maxItems":64,"items":string(64)},
                    "pages":{"type":"array","maxItems":64,"items":string(64)},
                    "sampleFonts":{"type":"array","maxItems":80,"items":string(128)},
                    "guidelines":{"type":"array","maxItems":32,"items":string(256)}
                }),
                &["schemaVersion", "iconTargets", "roles", "pages", "sampleFonts", "guidelines"],
            ),
        ),
        host_entry(
            "theme.draft_patch",
            "oneboard_theme_draft_patch",
            "theme.ui",
            "Apply a temporary non-persistent CSS or JSON draft patch for live theme preview, or cancel preview.",
            "confirm",
            Some("com.oneboard.plugin.theme-studio"),
            object(
                json!({
                    "baseThemeID":string(128),
                    "css":string(262144),
                    "themeJSON":string(262144),
                    "cancel":{"type":"boolean","default":false}
                }),
                &[],
            ),
            object(
                json!({
                    "previewing":boolean,
                    "themeID":string(128),
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "diagnostics":{"type":"array","maxItems":50,"items":string(256)}
                }),
                &["previewing", "themeID", "revision", "diagnostics"],
            ),
        ),
        host_write_entry(
            "theme.save",
            "oneboard_theme_save",
            "theme.write",
            "Persist the current theme draft as a custom theme (never overwriting built-in themes).",
            "confirm",
            Some("com.oneboard.plugin.theme-studio"),
            object(
                json!({
                    "name":string(128),
                    "createCopy":{"type":"boolean","default":false},
                    "apply":{"type":"boolean","default":true},
                    "expectedRevision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["expectedRevision"],
            ),
            object(
                json!({
                    "id":string(128),
                    "name":string(128),
                    "activeThemeID":string(128),
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["id", "name", "activeThemeID", "revision"],
            ),
        ),
        host_write_entry(
            "theme.import_asset",
            "oneboard_theme_import_asset",
            "theme.write",
            "Safely validate and import a local image asset into the active theme draft (wallpaper, darkWallpaper, mascot, sticker, or icon).",
            "confirm",
            Some("com.oneboard.plugin.theme-studio"),
            object(
                json!({
                    "sourcePath":path_str,
                    "kind":{"type":"string","enum":["wallpaper","darkWallpaper","mascot","sticker","icon"]},
                    "targetID":string(128)
                }),
                &["sourcePath", "kind"],
            ),
            object(
                json!({
                    "relativePath":string(256),
                    "kind":string(32),
                    "previewing":boolean,
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["relativePath", "kind", "previewing", "revision"],
            ),
        ),
        // --- app-uninstaller (2) ---
        host_entry(
            "apps.list",
            "oneboard_apps_list",
            "apps.read",
            "List installed applications in /Applications (read-only).",
            "safe",
            Some("com.oneboard.plugin.app-uninstaller"),
            object(
                json!({"limit":{"type":"integer","minimum":1,"maximum":100,"default":50}}),
                &[],
            ),
            object(
                json!({"apps":{"type":"array","maxItems":100,"items":string(256)}}),
                &["apps"],
            ),
        ),
        host_entry(
            "apps.open",
            "oneboard_apps_open",
            "apps.ui",
            "Open the application manager window.",
            "high",
            Some("com.oneboard.plugin.app-uninstaller"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "apps.query",
            "oneboard_apps_query",
            "apps.read",
            "Search installed applications across /Applications, /System/Applications, and ~/Applications with opaque appRef tokens.",
            "safe",
            Some("com.oneboard.plugin.app-uninstaller"),
            object(
                json!({
                    "query":opt_string(128),
                    "limit":{"type":"integer","minimum":1,"maximum":50,"default":20},
                    "offset":{"type":"integer","minimum":0,"maximum":2000,"default":0}
                }),
                &[],
            ),
            object(
                json!({
                    "apps":{"type":"array","maxItems":50,"items":object(
                        json!({"appRef":id,"name":string(256),"bundleID":opt_string(256),"version":opt_string(64)}),
                        &["appRef", "name"],
                    )},
                    "totalCount":{"type":"integer","minimum":0,"maximum":5000},
                    "hasMore":boolean
                }),
                &["apps", "totalCount", "hasMore"],
            ),
        ),
        host_entry(
            "apps.residue_preview",
            "oneboard_apps_residue_preview",
            "apps.read",
            "Read-only preview of matching app residue counts and sizes in user Library without deleting any files.",
            "confirm",
            Some("com.oneboard.plugin.app-uninstaller"),
            object(json!({"appRef":id}), &["appRef"]),
            object(
                json!({
                    "bundleID":string(256),
                    "categories":{"type":"array","maxItems":10,"items":object(
                        json!({"category":string(64),"itemCount":{"type":"integer","minimum":0,"maximum":100000},"totalBytes":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}}),
                        &["category", "itemCount", "totalBytes"],
                    )},
                    "totalBytes":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["bundleID", "categories", "totalBytes"],
            ),
        ),
        host_entry(
            "apps.helper_status",
            "oneboard_apps_helper_status",
            "apps.read",
            "Read app uninstaller privileged helper availability without installing or prompting.",
            "safe",
            Some("com.oneboard.plugin.app-uninstaller"),
            empty_in.clone(),
            object(json!({"pluginEnabled":boolean,"helperInstalled":boolean}), &["pluginEnabled", "helperInstalled"]),
        ),
        // --- gateway (2) ---
        host_entry(
            "gateway.status",
            "oneboard_gateway_status",
            "gateway.read",
            "Read gateway plugin status without modifying system routes.",
            "safe",
            Some("com.oneboard.plugin.gateway"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        host_entry(
            "gateway.health",
            "oneboard_gateway_health",
            "gateway.read",
            "Read redacted gateway helper health without listing profiles or modifying routes.",
            "safe",
            Some("com.oneboard.plugin.gateway"),
            empty_in.clone(),
            object(
                json!({"pluginEnabled":boolean,"helperAvailable":boolean,"state":string(64)}),
                &["pluginEnabled", "helperAvailable", "state"],
            ),
        ),
        host_entry(
            "gateway.open",
            "oneboard_gateway_open",
            "gateway.ui",
            "Open gateway controls panel.",
            "high",
            Some("com.oneboard.plugin.gateway"),
            empty_in.clone(),
            opened.clone(),
        ),
        // --- network-capture (2) ---
        host_entry(
            "capture.status",
            "oneboard_capture_status",
            "capture.read",
            "Read network capture plugin status without starting interception.",
            "safe",
            Some("com.oneboard.plugin.network-capture"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        host_entry(
            "capture.state",
            "oneboard_capture_state",
            "capture.read",
            "Read network capture active flag without starting interception, installing certs, or exposing headers/bodies.",
            "safe",
            Some("com.oneboard.plugin.network-capture"),
            empty_in.clone(),
            object(
                json!({"pluginEnabled":boolean,"isActive":boolean}),
                &["pluginEnabled", "isActive"],
            ),
        ),
        host_entry(
            "capture.open",
            "oneboard_capture_open",
            "capture.ui",
            "Open the network capture workspace.",
            "high",
            Some("com.oneboard.plugin.network-capture"),
            empty_in.clone(),
            opened.clone(),
        ),
        host_entry(
            "capture.summary",
            "oneboard_capture_summary",
            "capture.read",
            "Read offline capture session/request counts only (zero live interception, certs, headers, or bodies).",
            "confirm",
            Some("com.oneboard.plugin.network-capture"),
            empty_in.clone(),
            object(
                json!({
                    "sessionCount":{"type":"integer","minimum":0,"maximum":1000000},
                    "requestCount":{"type":"integer","minimum":0,"maximum":10000000},
                    "status":string_enum(&["ready", "uninitialized", "error"])
                }),
                &["sessionCount", "requestCount", "status"],
            ),
        ),
        // --- remote-desktop (2) ---
        host_entry(
            "remote.status",
            "oneboard_remote_status",
            "remote.read",
            "Read remote desktop plugin status without starting sessions.",
            "safe",
            Some("com.oneboard.plugin.remote-desktop"),
            empty_in.clone(),
            summary_out.clone(),
        ),
        host_entry(
            "remote.state",
            "oneboard_remote_state",
            "remote.read",
            "Read remote desktop pairing/session phase summary without exposing pairing codes, device IDs, input, or frames.",
            "safe",
            Some("com.oneboard.plugin.remote-desktop"),
            empty_in.clone(),
            object(
                json!({"pluginEnabled":boolean,"controlAllowed":boolean,"phase":string(64)}),
                &["pluginEnabled", "controlAllowed", "phase"],
            ),
        ),
        host_entry(
            "remote.open",
            "oneboard_remote_open",
            "remote.ui",
            "Open remote desktop settings.",
            "high",
            Some("com.oneboard.plugin.remote-desktop"),
            empty_in.clone(),
            opened.clone(),
        ),
        // --- mouse-scrolling (2) ---
        host_entry(
            "scrolling.status",
            "oneboard_scrolling_status",
            "scrolling.read",
            "Read mouse scrolling enhancement status.",
            "safe",
            Some("com.oneboard.plugin.mouse-scrolling"),
            empty_in.clone(),
            summary_out,
        ),
        host_write_entry(
            "scrolling.set_enabled",
            "oneboard_scrolling_set_enabled",
            "scrolling.write",
            "Enable or disable mouse scrolling enhancement.",
            "high",
            Some("com.oneboard.plugin.mouse-scrolling"),
            object(json!({"enabled":boolean}), &["enabled"]),
            object(json!({"enabled":boolean}), &["enabled"]),
        ),
        host_entry(
            "scrolling.settings",
            "oneboard_scrolling_settings",
            "scrolling.read",
            "Read reversible mouse scrolling enhancement settings and revision.",
            "safe",
            Some("com.oneboard.plugin.mouse-scrolling"),
            empty_in.clone(),
            object(
                json!({
                    "enabled":boolean,
                    "smooth":boolean,
                    "reverse":boolean,
                    "minimumStep":{"type":"integer","minimum":1,"maximum":100},
                    "speedTenths":{"type":"integer","minimum":1,"maximum":50},
                    "durationMs":{"type":"integer","minimum":100,"maximum":2000},
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["enabled", "smooth", "reverse", "minimumStep", "speedTenths", "durationMs", "revision"],
            ),
        ),
        host_write_entry(
            "scrolling.update",
            "oneboard_scrolling_update",
            "scrolling.write",
            "Update allowlisted reversible mouse scrolling settings at the expected revision.",
            "confirm",
            Some("com.oneboard.plugin.mouse-scrolling"),
            object(
                json!({
                    "expectedRevision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "smooth":boolean,
                    "reverse":boolean,
                    "minimumStep":{"type":"integer","minimum":1,"maximum":100},
                    "speedTenths":{"type":"integer","minimum":1,"maximum":50},
                    "durationMs":{"type":"integer","minimum":100,"maximum":2000}
                }),
                &["expectedRevision"],
            ),
            object(
                json!({
                    "enabled":boolean,
                    "smooth":boolean,
                    "reverse":boolean,
                    "minimumStep":{"type":"integer","minimum":1,"maximum":100},
                    "speedTenths":{"type":"integer","minimum":1,"maximum":50},
                    "durationMs":{"type":"integer","minimum":100,"maximum":2000},
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["enabled", "smooth", "reverse", "minimumStep", "speedTenths", "durationMs", "revision"],
            ),
        ),
        // --- Host P2 (4) ---
        host_entry(
            "host.settings_read",
            "oneboard_settings_read",
            "host.read",
            "Read allowlisted non-sensitive host preference values and revision.",
            "confirm",
            None,
            object(
                json!({"keys":{"type":"array","maxItems":16,"items":string_enum(&[
                    "app_language", "appAppearance", "calendarShowInMenuBar",
                    "launcher.commandPaletteEnabled", "launcher.launchpadEnabled",
                    "lanDrop.enabled", "lanDrop.ask"
                ])}}),
                &["keys"],
            ),
            object(
                json!({
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "values":{"type":"array","maxItems":16,"items":object(
                        json!({"key":string(64),"value":opt_string(128)}),
                        &["key", "value"],
                    )}
                }),
                &["revision", "values"],
            ),
        ),
        host_write_entry(
            "host.settings_patch",
            "oneboard_settings_patch",
            "host.ui",
            "Update an allowlisted non-sensitive host preference at the expected revision.",
            "confirm",
            None,
            object(
                json!({
                    "expectedRevision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "key":string_enum(&[
                        "app_language", "appAppearance", "calendarShowInMenuBar",
                        "launcher.commandPaletteEnabled", "launcher.launchpadEnabled",
                        "lanDrop.enabled", "lanDrop.ask"
                    ]),
                    "value":string(128)
                }),
                &["expectedRevision", "key", "value"],
            ),
            object(
                json!({"key":string(64),"value":string(128),"revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}}),
                &["key", "value", "revision"],
            ),
        ),
        host_write_entry(
            "host.menu_update",
            "oneboard_menu_update",
            "host.ui",
            "Update menu bar panel entry order at the expected revision (validated against the 16 baseline IDs).",
            "confirm",
            None,
            object(
                json!({
                    "expectedRevision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64},
                    "order":{"type":"array","maxItems":16,"items":string_enum(&[
                        "apps", "transfer", "remote", "clipboard", "todo", "tools",
                        "files", "capture", "newFile", "history", "search", "launchpad",
                        "gateway", "staging", "knowledge", "memory"
                    ])}
                }),
                &["expectedRevision", "order"],
            ),
            object(
                json!({
                    "order":{"type":"array","maxItems":16,"items":string(32)},
                    "revision":{"type":"integer","minimum":0,"maximum":9007199254740991_u64}
                }),
                &["order", "revision"],
            ),
        ),
        host_entry(
            "host.widget_snapshot",
            "oneboard_widget_snapshot",
            "host.read",
            "Read authorized widget snapshot summary (battery, quota, or schedule) without bypassing domain permissions.",
            "confirm",
            None,
            object(json!({"kind":string_enum(&["battery", "quota", "schedule"])}), &["kind"]),
            object(
                json!({
                    "kind":string(32),
                    "available":boolean,
                    "updatedAt":opt_string(64),
                    "summary":string(512)
                }),
                &["kind", "available", "summary"],
            ),
        ),
    ];

    let mut names = BTreeSet::new();
    let mut ids = BTreeSet::new();
    entries
        .into_iter()
        .map(|e| {
            assert!(names.insert(e.name) && ids.insert(e.action_id));
            assert!(matches!(e.risk, "safe" | "confirm" | "high"));
            ActionDescriptor {
                action_id: e.action_id,
                name: e.name,
                provider_id: e.provider_id,
                scope: e.scope,
                description: e.description,
                risk: e.risk,
                required_plugin: e.required_plugin,
                contract_version: 1,
                min_host_version: "1.0.34",
                min_provider_version: e.min_provider_version.unwrap_or_else(|| match e.provider_id {
                    "host" => "1.0.34",
                    "com.oneboard.plugin.text-tools" => "1.0.7",
                    "com.oneboard.plugin.todo" => "1.0.4",
                    "com.oneboard.plugin.calendar" => "1.0.11",
                    "com.oneboard.plugin.clipboard" => "1.0.12",
                    "com.oneboard.plugin.file-staging" => "1.0.13",
                    _ => unreachable!(),
                }),
                timeout_ms: 10_000,
                execution: if e.provider_id == "host" {
                    "host"
                } else {
                    "signedNative"
                },
                write: e.write,
                input_schema: e.input_schema,
                output_schema: e.output_schema,
            }
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn strict_inputs_and_outputs() {
        let tools = descriptors();
        assert_eq!(tools.len(), 120);
        for tool in &tools {
            assert!(matches!(tool.risk, "safe" | "confirm" | "high"));
            assert!(!conforms(&json!({"source":"host"}), &tool.input_schema));
            assert!(!conforms(&Value::Null, &tool.input_schema));
            assert!(!conforms(&json!({"path":"/tmp"}), &tool.output_schema));
        }
        let format = tools.iter().find(|t| t.action_id == "text.format_json").unwrap();
        let create = tools.iter().find(|t| t.action_id == "todo.create").unwrap();
        let transform = tools.iter().find(|t| t.action_id == "text.transform").unwrap();
        let schema = &format.input_schema;
        assert!(conforms(&json!({"text":"a".repeat(MAX_TEXT_BYTES)}), schema));
        assert!(!conforms(&json!({"text":"汉".repeat(MAX_TEXT_BYTES/3+1)}), schema));
        assert!(!conforms(&json!({"text":"{}","compact":0}), schema));
        assert!(conforms(&json!({"text":"{}","compact":false}), schema));
        assert!(!conforms(&json!({"text":"a\0b","idempotencyKey":"k"}), &create.input_schema));
        assert!(!conforms(&json!({"limit":0}), &tools[0].input_schema));
        assert!(!conforms(&json!({"limit":51}), &tools[0].input_schema));
        assert!(!conforms(&json!({"limit":true}), &tools[0].input_schema));
        assert!(!conforms(&json!({"id":"x","completed":true,"revision":1,"text":"private"}), &create.output_schema));
        assert!(conforms(&json!({"op":"sha256","text":"abc"}), &transform.input_schema));
        assert!(!conforms(&json!({"op":"eval_js","text":"abc"}), &transform.input_schema));
        let set_appearance = tools.iter().find(|t| t.action_id == "host.set_appearance").unwrap();
        let set_scrolling = tools.iter().find(|t| t.action_id == "scrolling.set_enabled").unwrap();
        assert!(set_appearance.write, "host.set_appearance mutates state and must require write lease");
        assert!(set_scrolling.write, "scrolling.set_enabled mutates state and must require write lease");
        let weather = tools.iter().find(|t| t.action_id == "weather.forecast").unwrap();
        let sample_weather = json!({
            "city": "示例市",
            "zone": "Asia/Shanghai",
            "source": "fixture",
            "fetchedAt": "2026-12-23T20:00:00+08:00",
            "stale": false,
            "days": [{
                "date": "2026-12-24",
                "condition": "雨夹雪",
                "lowC": -2,
                "highC": 4,
                "precipProbabilityMaxPct": 70,
                "precipTenthsMm": 13
            }]
        });
        assert!(conforms(&sample_weather, &weather.output_schema), "negative temp and precip must conform");
        let zero_precip = json!({
            "city": "示例市",
            "zone": "Asia/Shanghai",
            "source": "fixture",
            "fetchedAt": "2026-12-23T20:00:00+08:00",
            "stale": false,
            "days": [{
                "date": "2026-12-24",
                "condition": "晴",
                "lowC": -10,
                "highC": 0,
                "precipProbabilityMaxPct": 0,
                "precipTenthsMm": 0
            }]
        });
        assert!(conforms(&zero_precip, &weather.output_schema), "zero precip probability must conform");
        let bad_temp = json!({
            "city": "示例市",
            "zone": "Asia/Shanghai",
            "source": "fixture",
            "fetchedAt": "2026-12-23T20:00:00+08:00",
            "stale": false,
            "days": [{"date": "2026-12-24", "condition": "晴", "lowC": -101, "highC": 0}]
        });
        assert!(!conforms(&bad_temp, &weather.output_schema), "out-of-range signed int must be rejected");
        let float_temp = json!({
            "city": "示例市",
            "zone": "Asia/Shanghai",
            "source": "fixture",
            "fetchedAt": "2026-12-23T20:00:00+08:00",
            "stale": false,
            "days": [{"date": "2026-12-24", "condition": "晴", "lowC": -2.5, "highC": 4}]
        });
        assert!(!conforms(&float_temp, &weather.output_schema), "float must be rejected for integer field");
        assert_eq!(json!(ActionError::InvalidInput), "INVALID_INPUT");
    }
}
