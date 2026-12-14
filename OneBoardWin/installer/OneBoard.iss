; OneBoard for Windows — Inno Setup 6 每用户免管理员安装脚本骨架
; 仅安装至当前用户 %LOCALAPPDATA%\Programs\OneBoard，禁止触发 UAC 管理员提权。
; 编译示例：
;   iscc /DAppVersion=0.1.0 /DArch=x64 /DSourceDir=..\publish\win-x64 OneBoard.iss

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

#ifndef Arch
  #define Arch "x64"
#endif

#ifndef SourceDir
  #define SourceDir "..\publish\win-" + Arch
#endif

[Setup]
AppId={{8F2E441A-9E6D-4B5A-A3B7-1E0B7B3D92A1}
AppName=OneBoard
AppVersion={#AppVersion}
AppPublisher=OneBoard
AppPublisherURL=https://github.com/WLJDSG/OneBoard
DefaultDirName={localappdata}\Programs\OneBoard
DefaultGroupName=OneBoard
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed={#Arch == "arm64" ? "arm64" : "x64compatible"}
ArchitecturesInstallIn64BitMode={#Arch == "arm64" ? "arm64" : "x64compatible"}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
OutputDir=output
OutputBaseFilename=OneBoard-Setup-{#Arch}-{#AppVersion}
UninstallDisplayName=OneBoard ({#Arch})

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\OneBoard"; Filename: "{app}\OneBoard.exe"
Name: "{autodesktop}\OneBoard"; Filename: "{app}\OneBoard.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\OneBoard.exe"; Description: "{cm:LaunchProgram,OneBoard}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
; 安全红线：Phase 4 接入纯 Rust MITM 抓包后，卸载时自动吊销并清理当前用户存储中的 OneBoard CA 证书与代理租约
Filename: "{app}\OneBoard.exe"; Parameters: "--cleanup-mitm-cert --silent"; Flags: runhidden skipifdoesntexist
