# Apple 局域网设备发现

本 Swift 包在 Mac 上发布已启动的 HTTPS 服务，在 iPhone 上短时查找已配对电脑的新地址。加载库不会自动发起广播或搜索。它只负责 Bonjour 服务发现，配对与授权请参阅 [HTTPS 协议](../transport/README.md)。

## 接入宿主

使用支持 Swift 6.2 的工具链，将此目录作为本地 Swift 包添加到 iOS 和 macOS 工程，链接 `InboxDiscovery`。在两端宿主应用的 Info.plist 中合并以下声明。首次配对时在前台请求局域网访问，向用户说明用途，不要依赖后台任务弹出权限提示。

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>在本地网络中查找已配对的设备，传送收藏并取回文案。</string>
<key>NSBonjourServices</key>
<array>
    <string>_inspire-inbox._tcp</string>
</array>
```

若 Mac 应用开启 App Sandbox，还需要根据宿主收发行为配置网络客户端和网络服务器权限。库使用系统 Bonjour API，无须自行发送 UDP 广播。参见 [Apple TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)。

发布与搜索均在主线程执行。宿主应持有发布和搜索对象，直至显式停止或搜索完成。示例中的 `fingerprint` 必须来自桌面服务或手机端安全存储的配对记录。

```swift
import InboxDiscovery

@MainActor
final class DiscoveryHost {
    private let publisher = InboxAdvertisement()
    private let browser = InboxBrowser()

    func advertise(port: Int, fingerprint: String,
                   failure: @escaping (DiscoveryError) -> Void) throws {
        try publisher.start(server: PairedInbox(fingerprint: fingerprint),
                            port: port, onFailure: failure)
    }

    func find(fingerprint: String,
              completion: @escaping (Result<[Endpoint], DiscoveryError>) -> Void) throws {
        try browser.start(target: PairedInbox(fingerprint: fingerprint),
                          seconds: 5, completion: completion)
    }

    func stop() {
        browser.cancel()
        publisher.stop()
    }
}
```

## 设备身份与边界

Mac 端先将 HTTPS 服务绑定到选定网卡的私网地址，再发布服务实际端口。实例名为 `Inbox-` 加叶证书 DER 的 SHA-256 小写十六进制前 20 位，服务类型为 `_inspire-inbox._tcp.`，限于 `local.` 域。该名称在本地网络中可见，是公开的路由提示，不是身份证明。网络通告不包含配对码或设备令牌。

手机用 `InboxClient.fingerprint` 或钥匙串中已有的完整证书指纹搜索。成功结果只有 `host` 和 `port`，只选择 IPv4 私网地址及 IPv6 ULA。多网卡主机可能返回多个候选地址，依次用原来的 `client.at(address, port)` 建立固定指纹的 HTTPS 连接。严禁根据广告名称替换证书或签发新授权。

搜索默认五秒后结束。若电脑未唤醒、设备互相隔离或用户拒绝局域网权限，宿主保留待发送内容，稍后重试。服务已停止或网络变化时，宿主需要结束旧广播并重新发布。此模块不负责系统唤醒或常驻运行。

## 离线验证

在此目录执行 `swift test`。测试使用手工构造的本地内存地址数据，检查完整指纹要求、服务名称匹配、私网过滤、错误地址和启动参数。测试不广播、浏览或连接真实局域网。真实 iPhone 权限、跨设备发现以及休眠恢复仍需两台设备验证。
