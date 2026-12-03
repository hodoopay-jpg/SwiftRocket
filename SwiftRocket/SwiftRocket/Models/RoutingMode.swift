import Foundation

/// How traffic is split between the proxy and a direct connection.
///
/// Only the sing-box engine understands routing; the native engine always sends
/// everything through the proxy.
enum RoutingMode: String, Codable, CaseIterable, Identifiable {
    /// Everything goes through the proxy.
    case global
    /// Mainland Chinese domains and private networks bypass the proxy.
    case bypassMainland
    /// Uses sing-box remote rule-sets (geosite-cn / geoip-cn), the most accurate option.
    case smart

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .global: return "全局"
        case .bypassMainland: return "绕过大陆"
        case .smart: return "智能"
        }
    }

    var detail: String {
        switch self {
        case .global: return "所有流量都走代理，最简单直接"
        case .bypassMainland: return "内置约 50 条国内域名后缀直连，离线可用"
        case .smart: return "使用 sing-box 远程规则集（geosite-cn / geoip-cn），精度最高，需要联网下载"
        }
    }

    /// Domains that should always connect directly when `bypassMainland` is active.
    ///
    /// Kept as a plain suffix list on purpose: sing-box's geoip/geosite databases
    /// would mean shipping or downloading a multi-megabyte blob, and a curated list
    /// covers the overwhelming majority of real browsing.
    static let mainlandDomainSuffixes: [String] = [
        ".cn", ".中国", ".公司", ".网络",
        "baidu.com", "qq.com", "tencent.com", "weixin.qq.com", "wechat.com",
        "taobao.com", "tmall.com", "alipay.com", "aliyun.com", "alicdn.com",
        "jd.com", "360buyimg.com", "bilibili.com", "hdslb.com",
        "weibo.com", "sina.com.cn", "sinaimg.cn", "sohu.com", "163.com",
        "126.net", "127.net", "iqiyi.com", "youku.com", "douyin.com",
        "zhihu.com", "zhimg.com", "xiaohongshu.com", "xhscdn.com",
        "meituan.com", "dianping.com", "ctrip.com", "qunar.com",
        "csdn.net", "gitee.com", "cnblogs.com", "jianshu.com",
        "xiaomi.com", "mi.com", "huawei.com", "oppo.com", "vivo.com",
        "bytedance.com", "bytednsdoc.com", "feishu.cn", "dingtalk.com",
        "netease.com", "netease.im", "kuaishou.com", "douban.com",
    ]
}
