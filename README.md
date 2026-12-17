# sing-box-sss

基于 **Sing-box** 的 **VLESS-Reality + Hysteria2** 二合一交互式部署与中文管理脚本（适用于 Ubuntu 20.04+ / Debian 11+）。

## 功能特点

- **双协议共存**：同时配置 **VLESS-Reality** 与 **Hysteria2**。
- **交互式一步步安装**：支持选择节点连接地址（自定义域名、IPv4 或可选 IPv6），自定义 VLESS 端口与伪装域名（SNI）。
- **Hysteria2 默认优化与双端口模式**：
  - 默认主端口 `8443`（UDP）、伪装域名 `bing.com`、`salamander` 混淆、默认上下行带宽 `100 / 500 Mbps`。
  - 支持**默认端口跳跃（`20000-30000`）**与**单端口模式**，并可在安装或参数修改时切换。
- **高强度密码生成**：自动生成 32 位大小写字母 + 数字高熵密码（`HY2_PWD` 与 `HY2_OBFS`），支持后续修改或重新生成。
- **BBR 网络加速**：支持一键开启 `fq` + `bbr`。
- **分享链接与二维码**：支持输出 `vless://` 与 `hysteria2://` 分享链接及终端二维码。
- **快捷管理命令**：安装后可直接输入 `sb` 或 `hy2v` 进入中文管理面板，也支持 `sb info`、`sb status`、`sb restart` 等子命令。

## 一键启动

```bash
wget -O /usr/local/bin/sb https://raw.githubusercontent.com/你的GitHub用户名/sing-box-sss/main/install.sh && chmod +x /usr/local/bin/sb && sb
```

## 快捷命令

- `sb` / `hy2v` 或 `sb menu` / `hy2v menu`：打开中文管理面板
- `sb info` / `hy2v info`：查看节点参数、分享链接与二维码
- `sb status` / `hy2v status`：查看服务运行状态与日志
- `sb restart` / `hy2v restart`：重启 Sing-box 服务

## 注意事项

- 若使用云服务器（如阿里云、腾讯云、AWS、Oracle 等），需在控制台防火墙/安全组放行对应的 TCP（VLESS）与 UDP（Hysteria2 主端口及端口跳跃范围）端口。
- Hysteria2 使用自签证书时，客户端导入或扫码后需确认开启跳过证书验证（`insecure`）。
