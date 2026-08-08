# Xray VLESS REALITY 一键节点脚本

`xray-node.sh` 用于在采用 systemd 的 Linux VPS 上安装和维护一个
VLESS + TCP + REALITY + Vision 节点。脚本支持：

- 交互式配置或完整命令行参数；
- 通过 `geosite:*` 规则把指定网站送入 Cloudflare WARP 出口；
- IPv4 优先或 IPv6 优先（同时应用于直连和 WARP 出口）；
- 默认使用 Linux 双栈通配地址监听，同一端口可接收 IPv4 和 IPv6 客户端；
- 选择、查看和更新 Xray Core Release 版本；
- 自动适配 UFW、firewalld 或 iptables 开放入站 TCP 端口；
- 自定义 REALITY SNI，默认使用 `www.lovelive-anime.jp`；
- 下载 Xray 和 wgcf 官方 Release，并在安装前校验 SHA-256；
- 配置验证、原子替换和失败回滚。

## 快速开始

从 GitHub 一键下载并进入交互式安装菜单：

```bash
curl -fsSL https://raw.githubusercontent.com/yayitinyu/xray-node/main/xray-node.sh -o /tmp/xray-node.sh && sudo bash /tmp/xray-node.sh
```

脚本先保存到临时文件再执行，因此安装菜单仍能读取当前终端输入；若安装中断，
还可直接检查 `/tmp/xray-node.sh` 后重试。

使用本地文件：

```bash
chmod +x xray-node.sh
sudo ./xray-node.sh
```

直接执行会显示交互菜单。全自动安装示例：

```bash
sudo ./xray-node.sh install \
  --port 443 \
  --sni www.lovelive-anime.jp \
  --server-address 203.0.113.10 \
  --ip-preference 4 \
  --warp on \
  --warp-geosite google,netflix \
  --accept-warp-tos \
  --firewall auto \
  --xray-version latest \
  --non-interactive
```

首次启用 WARP 会注册一个 Cloudflare WARP 设备。交互模式会显示条款链接并询问；
非交互模式必须显式传入 `--accept-warp-tos`。WARP 采用 Xray 内置的用户态
WireGuard 出口，仅命中所填 `geosite` 的流量会经过 WARP，不会改写 VPS 的系统默认路由。

## 常用操作

```bash
# 只更新到最新稳定版
sudo ./xray-node.sh update --xray-version latest

# 切换到指定版本（新核心会先验证现有配置）
sudo ./xray-node.sh update --xray-version v26.7.28

# 查看近期可选版本
./xray-node.sh versions

# 修改分流、IP 优先级、端口或 SNI，默认保留原 UUID/REALITY 密钥
sudo ./xray-node.sh configure

# 明确生成一套新身份；旧客户端链接将失效
sudo ./xray-node.sh configure --regenerate-identity

# 查看状态或重新打印客户端链接
sudo ./xray-node.sh status
sudo ./xray-node.sh client
```

`latest` 表示 GitHub 标记的最新稳定 Release；`versions` 也会列出近期预发布版本，
可把其中的版本号显式传给 `--xray-version`。例如 Xray `v26.7.28` 会按上游默认
拒绝低于 `v26.3.27` 的 Xray 客户端；如果连接被拒绝，应升级客户端核心，而不是在
服务端随意放宽 REALITY 的最低版本保护。

`--warp-geosite` 可写裸名称或完整名称，例如 `google,geosite:netflix`。
脚本会规范化为 `geosite:google,geosite:netflix`，并拒绝可能破坏 JSON 的字符。

## 支持范围与安全说明

- 支持带 systemd 的 Debian/Ubuntu、RHEL 系、openSUSE 和 Arch 系发行版；Xray/wgcf
  的 CPU 架构还必须存在对应官方 Release 资源。
- 脚本只会开启主机防火墙端口，无法修改云厂商安全组。安装后仍需确认安全组已放行相同 TCP 端口。
- 若 UFW 未启用，脚本只添加规则，不会自动启用 UFW，以免在没有 SSH 放行规则时把管理员锁在 VPS 外。
- 原生 nftables 规则集没有统一安全的插入位置，自动模式会给出提示而不盲目修改；可改用
  UFW/firewalld，或由管理员手动开放端口。
- 修改节点端口时会放行新端口，但不会擅自删除旧防火墙规则；确认没有其他服务使用后，
  可通过现有防火墙管理工具移除旧规则。
- REALITY 会把未通过鉴权的连接回落到 SNI 目标。配置中加入了上、下行回落限速以降低
  目标为 CDN 时被扫描滥用的风险；SNI 仍应选择 VPS 能稳定访问、TLS 1.3 行为合适的站点。
- 节点状态和 WARP 凭据保存在 `/etc/xray-node`，权限为 root-only；Xray 配置为
  `root:xray 0640`。请像保护密码一样保护这些文件。
- 每次覆盖现有安装前会在 `/etc/xray-node/backups` 留下快照。脚本不会自动删除旧快照。

完整参数可运行：

```bash
./xray-node.sh --help
```
