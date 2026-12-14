oneboard.registerCommand("formatClipboard", "格式化剪贴板文本", function (input) {
    var text = input || oneboard.clipboard.read();
    var autoTrim = oneboard.config.get("autoTrim") !== "false";
    var prefix = oneboard.config.get("prefix") || "";
    var result = autoTrim ? String(text).trim() : String(text);
    var formatted = prefix + result;
    oneboard.clipboard.write(formatted);
    return "已格式化 " + formatted.length + " 个字符";
});

function onConfigChanged(key, value) {
    oneboard.log("info", "Config updated: " + key + " = " + value);
}

function onAction(actionID) {
    if (actionID === "testFormat") {
        var prefix = oneboard.config.get("prefix") || "";
        var maxLines = oneboard.config.get("maxLines") || "200";
        return "规则就绪（前缀：" + prefix + "，最大行数：" + maxLines + "）";
    }
    return "OK";
}
