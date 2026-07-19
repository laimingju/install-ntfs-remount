# macOS NTFS Remount

一个面向 macOS 的 Bash 安装脚本，用于将系统以只读方式挂载的 NTFS 卷，通过 macFUSE 和 ntfs-3g 重新挂载为可写卷。

脚本会安装并注册系统级 LaunchDaemon，在服务加载时扫描已挂载的 NTFS 卷。它只接管能够确认是 Apple 原生只读 NTFS 挂载的卷，并跳过未挂载、已经可写或已由 FUSE 挂载的卷。

## 功能

- 支持 Intel 与 Apple Silicon Mac 的 Homebrew 路径
- 自动检测或安装 Homebrew、macFUSE 和 `ntfs-3g-mac`
- 使用 LaunchDaemon 在系统启动时执行扫描
- 提供环境诊断、模拟扫描、手动执行和日志查看命令
- 使用锁目录避免多个扫描实例同时运行
- 挂载失败后尝试恢复为系统默认挂载
- 默认根据 `Windows/System32/config` 目录结构跳过 Windows 系统卷

## 系统要求

- macOS
- 管理员权限（需要 `sudo`）
- 可用的网络连接（安装缺失依赖时需要）
- 一个正常关闭、未休眠且文件系统状态正常的 NTFS 卷

> [!WARNING]
> NTFS 写入和卷的卸载/重新挂载存在数据风险。请先备份重要数据，并在执行前关闭正在使用目标磁盘文件的应用。Windows 的“快速启动”、休眠或未正常关机可能导致 ntfs-3g 拒绝写入。

## 安装

克隆仓库并进入项目目录：

```bash
git clone <repository-url>
cd install-ntfs-remount
```

先检查脚本内容，然后执行安装：

```bash
sudo bash install-ntfs-remount.sh install
```

安装过程可能会：

1. 自动安装 Homebrew（未检测到时）。
2. 通过 Homebrew 安装 macFUSE。
3. 添加 `gromgit/fuse` tap 并安装 `ntfs-3g-mac`。
4. 写入 `/usr/local/sbin/ntfs-remount.sh`。
5. 注册 `/Library/LaunchDaemons/com.local.ntfs-remount.plist`。
6. 创建日志 `/var/log/ntfs-remount.log`。

首次安装 macFUSE 后，可能需要前往“系统设置 → 隐私与安全”批准系统扩展并重启 Mac。

## 使用方法

```bash
# 查看环境和服务状态
sudo bash install-ntfs-remount.sh doctor

# 模拟扫描，只报告将处理的卷，不进行卸载或重挂载
sudo bash install-ntfs-remount.sh test

# 立即执行一次扫描和重挂载
sudo bash install-ntfs-remount.sh run

# 查看最近 200 行日志
sudo bash install-ntfs-remount.sh logs

# 重新安装运行脚本并修复服务配置
sudo bash install-ntfs-remount.sh repair

# 显示帮助
bash install-ntfs-remount.sh help
```

LaunchDaemon 加载后最多等待 60 秒，寻找已由 macOS 以只读方式挂载的 NTFS 卷。默认服务并非持续的磁盘热插拔监听器；若插入磁盘时服务已结束，可手动运行 `run`。

## Windows 系统卷保护

生成的运行脚本默认设置：

```bash
EXCLUDE_SYSTEM_VOLUME=true
```

扫描器会在卸载前逐级、大小写不敏感地检查挂载点下是否存在 `Windows/System32/config`。匹配的卷会被视为 Windows 系统卷并跳过；判断不依赖卷名、设备号、UUID 或磁盘是否内置，因此无卷标的 `/Volumes/Untitled` 和 Windows To Go 也适用。仅有 `Windows` 目录的普通数据盘不会被误判。

如确实需要恢复原有行为，可将已安装的 `/usr/local/sbin/ntfs-remount.sh` 中该值改为 `false`。再次执行 `install` 或 `repair` 会重新生成运行脚本，并恢复默认的 `true`。

## 卸载

```bash
sudo bash install-ntfs-remount.sh uninstall
```

卸载会移除 LaunchDaemon 和运行时脚本，但会保留 Homebrew、macFUSE、ntfs-3g 以及现有日志。

## 故障排查

安装或挂载失败时，依次运行：

```bash
sudo bash install-ntfs-remount.sh doctor
sudo bash install-ntfs-remount.sh logs
```

常见原因包括：

- macFUSE 尚未在“隐私与安全”中批准，或批准后尚未重启。
- NTFS 卷仍处于 Windows 休眠或快速启动状态。
- 卷正在被应用占用，导致 `diskutil unmount` 失败。
- NTFS 文件系统为脏卷，需要先在 Windows 中运行磁盘检查并正常关机。

## 开发与检查

```bash
bash -n install-ntfs-remount.sh
shellcheck install-ntfs-remount.sh
```

行为变更应先使用 `test` 模式验证，再在已备份的测试磁盘上进行实际挂载测试。贡献规范参见 [AGENTS.md](AGENTS.md)。
