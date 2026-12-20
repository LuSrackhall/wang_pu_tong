; 旺铺通 Windows 安装包（Inno Setup 6）
; 构建方式：build-installer.ps1 传入 AppVersion / OutputDir / SourceDir / VcRedist。

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif
#ifndef SourceDir
  #define SourceDir "..\build\windows\x64\runner\Release"
#endif
#ifndef VcRedist
  #define VcRedist "..\..\..\..\tools\windows\vc_redist.x64.exe"
#endif

[Setup]
AppId={{7D9A5C46-6F40-4F5A-9A6E-5B1C0B4D7A21}
AppName=旺铺通
AppVersion={#AppVersion}
AppVerName=旺铺通 {#AppVersion}
AppPublisher=WangPuTong
AppPublisherURL=https://github.com/LuSrackhall/wang_pu_tong
DefaultDirName={localappdata}\WangPuTong
DefaultGroupName=旺铺通
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir={#OutputDir}
OutputBaseFilename=wangputong-setup-{#AppVersion}-x64
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\pos_app.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
CloseApplications=yes
RestartApplications=no
MinVersion=10.0

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务："; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#VcRedist}"; DestDir: "{app}\runtime"; DestName: "vc_redist.x64.exe"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\旺铺通"; Filename: "{app}\pos_app.exe"
Name: "{autodesktop}\旺铺通"; Filename: "{app}\pos_app.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\runtime\vc_redist.x64.exe"; Parameters: "/install /quiet /norestart"; StatusMsg: "正在安装 VC++ 运行库..."; Flags: waituntilterminated skipifsilent
Filename: "{app}\pos_app.exe"; Description: "启动旺铺通"; Flags: nowait postinstall skipifsilent
