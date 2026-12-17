# sing-box-sss

基于 **Sing-box** 的 **VLESS-Reality + Hysteria2** 二合一交互式部署与中文管理脚本，支持 **Alpine Linux (OpenRC)**、**Debian** 与 **Ubuntu (systemd)**。

## 功能特点

- **双协议共存**：同时配置 **VLESS-Reality** 与 **Hysteria2**。
- **NAT 傻瓜式一键部署**：单端口默认 **UDP `55555`**（Hysteria2）与 **TCP `55556`**（VLESS-Reality），自动探测公网 IP、生成高熵密码与密钥、开启 BBR，并直接输出分享链接与二维码。
- **多系统兼容**：自动适配 **Alpine Linux**（`apk` + OpenRC）与 **Debian / Ubuntu**（`apt` + `systemd`）。
- **一步步自定义安装与参数修改**：支持域名 / IPv4 / 可选 IPv6、端口跳跃（默认 `20000-30000`）与单端口切换、Hy2 默认伪装 `bing.com` + `salamander` 混淆、带宽调整与 BBR 加速。
- **快捷管理命令**：安装后可直接输入 `sb` 或 `hy2v` 进入中文管理面板，也支持 `sb nat`、`sb info`、`sb status`、`sb restart` 等子命令。

## 一键启动

```bash
wget -O /usr/local/bin/sb https://raw.githubusercontent.com/你的GitHub用户名/sing-box-sss/main/install.sh && chmod +x /usr/local/bin/sb && sb
```

## 快捷命令

- `sb` / `hy2v` 或 `sb menu` / `hy2v menu`：打开中文管理面板
- `sb nat` / `hy2v nat`：直接执行 NAT 傻瓜式一键部署（UDP `55555` / TCP `55556`）
- `sb info` / `hy2v info`：查看节点参数、分享链接与二维码
- `sb status` / `hy2v status`：查看服务运行状态与日志
- `sb restart` / `hy2v restart`：重启 Sing-box 服务

## 注意事项

- 若使用 NAT VPS 或云服务器，需在控制台/端口转发规则中放行或映射对应的 UDP（Hysteria2）与 TCP（VLESS）端口。
- Hysteria2 使用自签证书时，客户端导入或扫码后需确认开启跳过证书验证（`insecure`）。
