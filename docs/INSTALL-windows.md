# 旺铺通 Windows 安装说明

适用于 Windows 10 / 11 x64。

## 运行时前置条件

旺铺通由 Flutter/Windows 构建，`pos_app.exe` 与插件 DLL 静态依赖 Microsoft Visual C++
2015-2022 x64 运行库（`MSVCP140.dll`、`VCRUNTIME140.dll`、`VCRUNTIME140_1.dll`）。
发布包已随包内置官方签名的 `vc_redist.x64.exe`，**不需要管理员权限**：

- 安装包会在安装完成后静默安装该运行库，然后启动应用。
- 便携包解压后，如启动报 DLL 不存在，请先运行 `runtime\vc_redist.x64.exe`
  （`/install /quiet /norestart` 可静默安装），再运行 `pos_app.exe`。

运行库来自 Microsoft 官方永久链接 `https://aka.ms/vc14/vc_redist.x64.exe`，可合法再分发。

## 安装包（推荐）

1. 从 GitHub Release 下载 `wangputong-setup-<version>-x64.exe`。
2. 双击运行，按向导完成安装（默认安装到当前用户的
   `%LOCALAPPDATA%\WangPuTong`，无需管理员权限）。
3. 安装完成后勾选“启动旺铺通”即可使用；安装包已自动处理 VC++ 运行库。

## 便携包

1. 下载 `wangputong-windows-x64-portable-<version>.zip` 并解压到任意目录。
2. 首次使用时，若目标机器缺少运行库，先运行 `runtime\vc_redist.x64.exe`。
3. 运行 `pos_app.exe`。

## 校验

Release 页面提供 `SHA256SUMS-windows.txt`。PowerShell 可执行：

```powershell
Get-FileHash .\wangputong-setup-<version>-x64.exe -Algorithm SHA256
```

与清单中的哈希一致后再安装。

## 已知限制

当前 Windows 产物未签名，仅用于内部与种子店测试；首次运行可能触发 Windows SmartScreen
警告，确认来源后选择“仍要运行”。
