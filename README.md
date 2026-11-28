# 酷安去广告 / 去遥测（iOS 16.7.4 · com.coolapk.app）

一个仓库产三样东西：**dylib**、**deb 插件**、**注入好的 IPA**。
CI 在 `macos-latest` 上编译（公开仓库免费），产物在 **Actions → build → artifact `coolapk-noads`**。

## 做了什么

| # | 层 | 手段 |
|---|---|---|
| 1 | 聚合广告 SDK | `ABUAdSDKManager +initSDKWithAppId:config:` / `-registerAppID:` / `+setAppID:` 置空 → TopOn 聚合（穿山甲/GDT/Sigmob/Tanx…）永不初始化，**云端下发的广告位也拿不到填充** |
| 2 | 穿山甲直连 | `BUAdSDKManager +startWithSyncCompletionHandler:`、`+startWithAsyncCompletionHandler:` 置空 |
| 3 | App 自己的广告 | `TXAdSplashManager -getSplashAdsWithAdsDataBlock:*`、`-preGetSplashAdData` 置空；`ABUNativeAdsManager -loadAdData*` 置空 |
| 4 | 网络层 | 自定义 `NSURLProtocol` 拦截 umeng / bugly / TPNS / snssdk(toutiao) / tanx / mmstat / ut.taobao 等域名，以及 `/v3/mobile/log/upload`、`/v6/statistics` |
| 5 | 服务端下发 | Hook `+[NSJSONSerialization JSONObjectWithData:options:error:]`，递归剔除含 `sponsorInfo / sponsorCard / sponsorType / adInfo` 或 `entityType=sponsor*` 的实体（信息流广告卡） |
| 6 | 遥测 | `UMConfigure` / `MobClick` / `Bugly` 初始化与上报全部 no-op；`ASIdentifierManager.advertisingIdentifier` 归零、`isAdvertisingTrackingEnabled` = NO |

临时停用全部行为：`noads.disabled = YES`（NSUserDefaults bool）。

## 产物 1：dylib

Actions → build → artifact `coolapk-noads` → `NoAds.dylib`

- 越狱：TrollFools 注入，或放进 `/usr/lib/TweakInject/` 并配 plist
- 非越狱：Sideloadly / eSign / TrollFools 注入到已装的酷安

## 产物 2：deb

- `com.coolapk.noads_1.0.0.deb` —— rootful（`/Library/MobileSubstrate/DynamicLibraries/`）
- `com.coolapk.noads_1.0.0_rootless.deb` —— rootless（`/var/jb/...`，Dopamine / palera1n rootless）

装完 respring。

## 产物 3：注入好的 IPA

手动触发 workflow 并传 ipa 直链（push 触发时没有这个输入，只出 dylib+deb）：

```
Actions → build → Run workflow → ipa_url = https://.../Coolapk.ipa
```

产物里是 `Coolapk_noads.ipa`（已注入 + `codesign -s -`）：

- **TrollStore**：直接装
- **Sideloadly / eSign**：用自己的证书再签一遍

本地 macOS 一步出包：

```bash
./build.sh /path/to/酷安.ipa
```

## 自己构建

```bash
./build.sh                                                    # dylib + deb
python3 tools/make_deb.py NoAds.dylib out --rootless
python3 tools/inject_dylib.py in.ipa out.ipa NoAds.dylib --sign -
```

`tools/inject_dylib.py`：纯 Python 的 Mach-O 注入器 —— 把 dylib 放进 `Frameworks/`，加一条
`LC_LOAD_DYLIB @executable_path/Frameworks/NoAds.dylib`，删掉 `_CodeSignature` / `SC_Info` /
`embedded.mobileprovision` 后重打包。
`tools/make_deb.py`：手写 ar + tar.gz，不需要 `dpkg-deb`。

## 广告还在？

1. Console 看有没有 `[NoAds] loaded (enabled=1)`，没有就是 dylib 没加载；
2. 有日志还有广告：抓包看域名，加进 `NABlockedHosts()`；
3. 信息流“官方广告”是服务端 JSON 实体，抓一条响应把特征键名加进 `NAIsAdDict()`。

## 说明

仅用于个人设备改善体验，风险自担。
