# OneBoardWin/installer

Windows 端安装包与绿色便携版打包脚本目录。

## 文件

- `OneBoard.iss`：Inno Setup 6 每用户免管理员（`PrivilegesRequired=lowest`）安装脚本骨架，内置卸载清理 MITM CA 证书钩子。
- `pack-portable.ps1`：绿色便携版 `.zip` 打包脚本，自动生成 `.sha256` 并校验 30–50MB 基础包体积预算。
