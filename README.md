# Xray VLESS REALITY 一键节点脚本

`xray-node.sh` 用于在采用 systemd 的 Linux VPS 上安装和维护一个
VLESS + TCP + REALITY + Vision 节点。脚本支持：

- 交互式配置或完整命令行参数；
- 常驻交互式主菜单，执行操作后自动回到菜单，只有选择退出才结束；
- 一键安装中可直接注册并启用 WARP，后续也可单独开关；
- 代理、出口、分流规则和匹配项均可按编号选择，并可用 `0` 随时返回；
- 可本地导入 `vless://`、`vmess://`、`trojan://` 和 `ss://` 分享链接，也可向导添加 SOCKS5/HTTP 代理；
- 分流同时支持 Geosite、域名、IPv4、IPv6 和 CIDR，规则可添加、编辑、迁移出口或删除；
- IPv4 优先或 IPv6 优先（同时应用于直连和 WARP 出口）；
- 默认使用 Linux 双栈通配地址监听，同一端口可接收 IPv4 和 IPv6 客户端；
- 选择、查看和更新 Xray Core Release 版本；
- 自动适配 UFW、firewalld 或 iptables 开放入站 TCP 端口；
- 自定义 REALITY SNI，默认使用 `www.lovelive-anime.jp`；
- 下载 Xray 和 wgcf 官方 Release，并在安装前校验 SHA-256；
- 配置验证、原子替换和失败回滚；
- 经明确确认后，一键停止服务并清除脚本托管的程序、配置、凭据和备份。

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

直接执行会显示常驻交互菜单。一键安装会依次询问节点、WARP 和初始分流设置；
已安装后可逐项修改某一个设置，无须重新填写整套配置。
全自动安装示例：

```bash
sudo ./xray-node.sh install \
  --port 443 \
  --sni www.lovelive-anime.jp \
  --server-address 203.0.113.10 \
  --ip-preference 4 \
  --warp on \
  --warp-route geosite:google,domain:example.com,ip:198.51.100.10 \
  --accept-warp-tos \
  --firewall auto \
  --xray-version latest \
  --non-interactive
```

首次启用 WARP 会注册一个 Cloudflare WARP 设备。交互模式会显示条款链接并询问；
非交互模式必须显式传入 `--accept-warp-tos`。WARP 采用 Xray 内置的用户态
WireGuard 出口，不会改写 VPS 的系统默认路由。一键安装时可直接填写初始分流，之后
仍可从“节点设置”开关 WARP，停用时保留账号和规则。

## 第三方代理与分流

第三方代理菜单支持：

- 粘贴 VLESS、VMess、Trojan 或 Shadowsocks 分享链接；链接名称会作为默认代理名称；
- 通过向导添加 SOCKS5 或 HTTP 代理；
- 按编号查看或删除代理，无须输入完整 `proxy-*` TAG。

例如可直接导入：

```text
vless://UUID@203.0.113.20:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.example.com&fp=chrome&pbk=PUBLIC_KEY&sid=SHORT_ID&type=tcp&headerType=none#Tokyo
```

脚本只在本机解析链接，不会把节点凭据提交给在线转换服务。当前支持范围为：

- VLESS：TCP + REALITY、`encryption=none`、`headerType=none`，支持 Vision；
- VMess：版本 2、`alterId=0`、TCP 或 WebSocket，可使用 TLS；
- Trojan：TCP + TLS；
- Shadowsocks：SIP002 或旧版完整 Base64 链接，支持 Xray Core 提供的 AEAD/2022 加密方式，
  暂不支持 SIP003 插件。

不在上述范围内的传输或安全层会被明确拒绝。生成的出站会先合入候选配置并执行 Xray
校验，失败时不会启用。当前 Xray Core 会对 VMess、Trojan 和 Shadowsocks 输出弃用警告；
兼容导入不等于推荐新部署，长期使用仍应优先选择 VLESS。HTTP 和 SOCKS5 自身不加密，
不应直接用于不可信公网。

分流菜单先按编号选择 `direct`、`block`、`warp` 或某个 `proxy-*` 出口，再选择匹配类型：

- Geosite，例如 `openai`、`google`；
- 域名，例如 `chatgpt.com`，同时匹配该域名及其子域名；
- IP/CIDR，例如 `198.51.100.10`、`203.0.113.0/24` 或 `2001:db8::/32`。

“添加规则”会把新匹配项合并到同一出口的现有规则。“编辑规则”可替换全部匹配项、继续
添加、逐项删除或修改出口；“删除规则”会在确认后删除该出口的整条规则。每次修改都先
保留旧状态，候选 Xray 配置验证或服务重启失败时自动恢复。若出口当前不可用，其规则会
保留但不写入活动配置；未命中的流量默认直连。

## 常用操作

```bash
# 交互模式按编号选择近期版本，输入 0 返回
sudo ./xray-node.sh update

# 只更新到最新稳定版
sudo ./xray-node.sh update --xray-version latest

# 切换到指定版本（新核心会先验证现有配置）
sudo ./xray-node.sh update --xray-version v26.7.28

# 查看近期可选版本
./xray-node.sh versions

# 进入逐项设置菜单；修改端口、SNI、IP 优先级或 WARP 时保留节点身份
sudo ./xray-node.sh configure

# 明确生成一套新身份；旧客户端链接将失效
sudo ./xray-node.sh configure --regenerate-identity

# 直接打开 WARP、分流和第三方代理管理菜单
sudo ./xray-node.sh warp
sudo ./xray-node.sh routing
sudo ./xray-node.sh proxy

# 查看状态或重新打印客户端链接
sudo ./xray-node.sh status
sudo ./xray-node.sh client

# 一键卸载；交互模式需输入 UNINSTALL 确认
sudo ./xray-node.sh uninstall

# 自动化环境中的明确清理
sudo ./xray-node.sh uninstall --yes --non-interactive
```

`latest` 表示 GitHub 标记的最新稳定 Release；`versions` 也会列出近期预发布版本，
可把其中的版本号显式传给 `--xray-version`。例如 Xray `v26.7.28` 会按上游默认
拒绝低于 `v26.3.27` 的 Xray 客户端；如果连接被拒绝，应升级客户端核心，而不是在
服务端随意放宽 REALITY 的最低版本保护。

`--warp-geosite` 保留兼容，裸名称仍按 Geosite 处理。新的 `--warp-route` 可混合写入
`geosite:google,domain:example.com,ip:198.51.100.0/24`；不同类型必须带前缀，
IPv6/CIDR 也会在写入前校验。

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
- 导入的代理凭据保存在 `/etc/xray-node/proxies`，分流规则保存在
  `/etc/xray-node/routes.conf`，两者同样只允许 root 读取。
- 每次覆盖现有安装前会在 `/etc/xray-node/backups` 留下快照。脚本不会自动删除旧快照。
- 卸载会删除上述状态目录（包括凭据和快照）以及脚本管理的 Xray/wgcf 文件；为避免影响
  同机其他服务，不会自动删除无法确认归属的防火墙规则或 `xray` 系统用户。

完整参数可运行：

```bash
./xray-node.sh --help
```
