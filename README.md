# Xray VLESS REALITY 一键节点脚本

`xray-node.sh` 用于在采用 systemd 的 Linux VPS 上安装和维护一个
VLESS + REALITY 节点（支持 TCP Vision 与 XHTTP / SplitHTTP）。脚本支持：

- 交互式配置或完整命令行参数；
- 常驻交互式主菜单，执行操作后自动回到菜单，只有选择退出才结束；
- 支持 **TCP (XTLS Vision)** 与 **XHTTP (SplitHTTP)** 两种传输协议模式；
- 一键安装中可直接注册并启用 WARP，后续也可单独开关；
- 分流支持 **Direct 默认**、**Direct-V4 (强制/优先 IPv4)**、**Direct-V6 (强制/优先 IPv6)**、**WARP**、**Block** 及第三方代理出口；
- 可单独设置 Direct 直连出口的 IP 解析策略（IPv4 优先、IPv6 优先、仅 IPv4、仅 IPv6、AsIs）；
- 代理、出口、分流规则和匹配项均可按编号选择，并可用 `0` 随时返回；
- 本地导入 `vless://`、`vmess://`、`trojan://`、`ss://`、`socks5://` 及 `http://` / `https://` 分享链接，也可向导添加 SOCKS5/HTTP 代理；
- 分流同时支持 Geosite、域名、IPv4、IPv6 和 CIDR，规则可添加、编辑、迁移出口或删除；
- 独立更新 GeoFiles 规则库（`geoip.dat` 与 `geosite.dat`），支持 SHA-256 完整性校验；
- 统一的 Xray Core 版本管理（查看当前版本、列出近期 Release、一键升级或切换）；
- 默认使用 Linux 双栈通配地址监听，同一端口可接收 IPv4 和 IPv6 客户端；
- 自动适配 UFW、firewalld 或 iptables 开放入站 TCP 端口；
- 自定义 REALITY SNI，默认使用 `www.lovelive-anime.jp`；
- 下载 Xray、GeoFiles 和 wgcf 官方 Release，并在安装前校验 SHA-256；
- 配置验证、原子替换和失败回滚；
- 经明确确认后，一键停止服务并清除脚本托管的程序、配置、凭据和备份。

## 快速开始

从 GitHub 一键下载并进入交互式安装菜单：

```bash
curl -fsSL https://raw.githubusercontent.com/yayitinyu/xray-node/main/xray-node.sh -o /tmp/xray-node.sh && sudo bash /tmp/xray-node.sh
```

使用本地文件：

```bash
chmod +x xray-node.sh
sudo ./xray-node.sh
```

直接执行会显示常驻交互菜单。一键安装会依次询问节点传输（TCP / XHTTP）、端口、SNI、WARP 和初始分流设置；
已安装后可逐项修改某一个设置，无须重新填写整套配置。
全自动安装示例：

```bash
sudo ./xray-node.sh install \
  --port 443 \
  --sni www.lovelive-anime.jp \
  --network tcp \
  --server-address 203.0.113.10 \
  --ip-preference 4 \
  --warp on \
  --warp-route geosite:google,domain:example.com,ip:198.51.100.10 \
  --accept-warp-tos \
  --firewall auto \
  --xray-version latest \
  --non-interactive
```

启用 XHTTP 传输示例：

```bash
sudo ./xray-node.sh install \
  --port 443 \
  --network xhttp \
  --xhttp-path /my_xhttp \
  --xhttp-mode auto \
  --non-interactive
```

## 第三方代理与分流

第三方代理菜单支持：

- 粘贴 VLESS、VMess、Trojan、Shadowsocks、SOCKS5 或 HTTP/HTTPS 分享链接；
- 通过向导添加 SOCKS5 或 HTTP 代理；
- 按编号查看或删除代理，无须输入完整 `proxy-*` TAG。

例如可直接导入：

```text
vless://UUID@203.0.113.20:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.example.com&fp=chrome&pbk=PUBLIC_KEY&sid=SHORT_ID&type=tcp&headerType=none#Tokyo
socks5://user:password@198.51.100.20:1080#MySocks
https://198.51.100.30:8443#MyHttpsProxy
```

分流菜单先按编号选择出口（`direct`、`direct-v4`、`direct-v6`、`block`、`warp` 或某个 `proxy-*` 出口），再选择匹配类型：

- Geosite，例如 `openai`、`google`；
- 域名，例如 `chatgpt.com`，同时匹配该域名及其子域名；
- IP/CIDR，例如 `198.51.100.10`、`203.0.113.0/24` 或 `2001:db8::/32`。

“添加规则”会把新匹配项合并到同一出口的现有规则。“编辑规则”可替换全部匹配项、继续
添加、逐项删除或修改出口；“删除规则”会在确认后删除该出口的整条规则。

## 常用操作

```bash
# 查看当前已安装版本与近期版本列表，并可输入编号更新或切换
sudo ./xray-node.sh update

# 只更新到最新稳定版
sudo ./xray-node.sh update --xray-version latest

# 切换到指定版本
sudo ./xray-node.sh update --xray-version v26.7.28

# 一键更新 GeoFiles 规则库 (geoip.dat & geosite.dat)
sudo ./xray-node.sh geodata

# 进入逐项设置菜单；修改端口、SNI、传输协议、IP/Direct 策略或 WARP 时保留节点身份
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

完整参数可运行：

```bash
./xray-node.sh --help
```
