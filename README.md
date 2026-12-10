# DeepinWine 企业微信一键修复 (deepin-wxwork-fix)

适用于 **Debian / KDE Plasma (Wayland + XWayland) + DeepinWine10** 下的企业微信 (`com.qq.weixin.work.deepin`)，全本地化、无参数一键修复。

## 修复内容

1. **弹窗闪烁 / 桌面卡死**：在 Wine `user.reg` 启用 `UseTakeFocus=Y`、`ShapeLayeredWindows=Y`，并在 KDE `kwinrulesrc` 中强制焦点防护（`fsplevel=4`）。
2. **邮件预览空白 / 内置浏览器崩溃**：通过 `adj.dll` 代理（源码 [src/adj_proxy.c](src/adj_proxy.c)，预编译 [bin/adj.dll](bin/adj.dll)）自动为 `WXWorkWeb.exe` 注入 `--no-sandbox`，并修正 Wine 10 下 `libcef.dll` 调用 `VirtualProtect` 返回 `PAGE_WRITECOPY` 导致 V8 冻结标志校验崩溃的问题。
3. **缓存清理**：清理旧版 `GPUCache` / `DawnCache` / `CefCache` 并热重载 KWin 规则。

## 使用

```bash
chmod +x fix.sh restore.sh
./fix.sh
```

升级企业微信后重新运行 `./fix.sh` 即可；如需回滚最近一次修改，执行 `./restore.sh`（备份自动保存在 `.backups/`，已配置 `.gitignore` 忽略）。

## 免责声明

- 本项目为个人业余开源脚本工具，按“现状”提供，不作任何明示或暗示的担保，不提供商业支持或客服服务，使用风险由使用者自行承担。
- 替换客户端 DLL 或修改 Wine/系统配置可能违反相关软件许可协议或使用条款；执行前请自行确认合规性并妥善备份个人数据与原始配置。
- 本项目为独立工具，与腾讯（企业微信）、统信/深度（Deepin / DeepinWine）及 KDE 项目均无任何关联。
