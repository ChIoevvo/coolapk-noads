// NoAds.m — 酷安 (com.coolapk.app) 去广告 / 去遥测 dylib
// 纯 ObjC + ObjC runtime，不依赖 Theos/Logos，clang 直接编 dylib
//
// 五层：
//   1. 掐聚合广告 SDK 初始化（TopOn/AnyThink + 穿山甲）→ 本地/云端下发的广告位都拿不到填充
//   2. 掐 App 自己的开屏/信息流广告请求
//   3. 网络层拦截广告与遥测域名（umeng / bugly / TPNS / 头条统计 / tanx / 淘宝 ut）
//   4. JSON 层过滤服务端下发的 sponsor 广告实体
//   5. 遥测 SDK no-op + IDFA 归零
//
// 开关：NSUserDefaults bool "noads.disabled" = YES 整体停用

#import <Foundation/Foundation.h>
#import <AdSupport/AdSupport.h>
#import <objc/runtime.h>

static BOOL NAEnabled(void) {
    static BOOL enabled = YES;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"noads.disabled"];
        enabled = !(v && [v boolValue]);
    });
    return enabled;
}

#pragma mark - runtime helpers

static id NA_zero0(id self, SEL _cmd) { return nil; }
static id NA_zero1(id self, SEL _cmd, id a) { return nil; }
static id NA_zero2(id self, SEL _cmd, id a, id b) { return nil; }

static void NAHookClass(Class c, SEL sel, IMP imp, const char *types) {
    if (!c || !sel) return;
    Method m = class_getClassMethod(c, sel);
    if (m) { method_setImplementation(m, imp); return; }
    class_addMethod(object_getClass((id)c), sel, imp, types ?: "@@:");
}

static void NAHookInst(Class c, SEL sel, IMP imp, const char *types) {
    if (!c || !sel) return;
    Method m = class_getInstanceMethod(c, sel);
    if (m) { method_setImplementation(m, imp); return; }
    class_addMethod(c, sel, imp, types ?: "@@:");
}

static Class NAClass(const char *name) { return objc_getClass(name); }

#pragma mark - 1/2. 广告 SDK 与广告请求

static void NAHookAds(void) {
    Class ABU = NAClass("ABUAdSDKManager");
    if (ABU) {
        // TopOn 初始化不执行 → 所有聚合广告位(穿山甲/GDT/Sigmob/Tanx...)都没有实例
        NAHookClass(ABU, @selector(initSDKWithAppId:config:), (IMP)NA_zero2, "@@:@@");
        NAHookClass(ABU, @selector(initSDKWithAppId:config:asyncCompletionHandler:), (IMP)NA_zero2, "@@:@@@");
        NAHookClass(ABU, @selector(setAppID:), (IMP)NA_zero1, "v@:@");
        NAHookInst(ABU, @selector(registerAppID:), (IMP)NA_zero1, "v@:@");
        NSLog(@"[NoAds] TopOn 初始化已拦截");
    }

    // 穿山甲直连
    Class BUD = NAClass("BUAdSDKManager");
    if (BUD) {
        NAHookClass(BUD, @selector(startWithSyncCompletionHandler:), (IMP)NA_zero1, "v@:?");
        NAHookClass(BUD, @selector(startWithAsyncCompletionHandler:), (IMP)NA_zero1, "v@:?");
        NSLog(@"[NoAds] 穿山甲初始化已拦截");
    }

    // 信息流/原生广告加载
    Class nativeMgr = NAClass("ABUNativeAdsManager");
    if (nativeMgr) {
        NAHookInst(nativeMgr, @selector(loadAdData), (IMP)NA_zero0, "v@:");
        NAHookInst(nativeMgr, @selector(loadAdDataWithCount:), (IMP)NA_zero1, "v@:q");
    }

    // 酷安自绘开屏（TX 广告位）
    Class txSplash = NAClass("TXAdSplashManager");
    if (txSplash) {
        NAHookInst(txSplash, @selector(getSplashAdsWithAdsDataBlock:), (IMP)NA_zero1, "v@:?");
        NAHookInst(txSplash, @selector(getSplashAdsWithAdsDataBlock:renderMode:), (IMP)NA_zero2, "v@:?q");
        NAHookInst(txSplash, @selector(preGetSplashAdData), (IMP)NA_zero0, "v@:");
        NSLog(@"[NoAds] 酷安开屏广告已拦截");
    }
}

#pragma mark - 3. 网络层：广告 / 遥测域名

static NSArray<NSString *> *NABlockedHosts(void) {
    static NSArray *hosts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hosts = @[
            // 友盟
            @"umeng.com", @"umengcloud.com", @"umeng.co", @"shumengkj.cn",
            // Bugly
            @"bugly.qq.com", @"bugly.qcloud.com", @"bugly.cros.wr.pvp.net",
            // 腾讯 TPNS
            @"tpns.tencent.com", @"tpns.io", @"tpns.qq.com",
            // 穿山甲 / 头条统计
            @"snssdk.com", @"toutiao.com", @"toutiaocloud.com", @"toutiaocloud.net",
            @"bytedance.com", @"pangle.io", @"pangolin-sdk-toutiao.com",
            // 阿里妈妈 tanx / 淘宝 ut 埋点
            @"tanx.com", @"mmstat.com", @"ut.taobao.com",
            // 其它统计
            @"google-analytics.com", @"doubleclick.net", @"adjust.com", @"appsflyer.com",
            @"growingio.com", @"sensorsdata.cn", @"getui.com", @"igexin.com",
        ];
    });
    return hosts;
}

static BOOL NAIsBlockedURL(NSURL *url) {
    NSString *host = url.host.lowercaseString;
    if (host.length == 0) return NO;
    for (NSString *suffix in NABlockedHosts()) {
        if ([host isEqualToString:suffix] || [host hasSuffix:[@"." stringByAppendingString:suffix]])
            return YES;
    }
    NSString *path = url.path.lowercaseString;
    if ([path containsString:@"/v3/mobile/log/upload"]) return YES;
    if ([path containsString:@"/v6/statistics"]) return YES;
    return NO;
}

@interface NABlockProtocol : NSURLProtocol
@end

@implementation NABlockProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if (!NAEnabled()) return NO;
    if ([NSURLProtocol propertyForKey:@"NAHandled" inRequest:request]) return NO;
    return NAIsBlockedURL(request.URL);
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }

- (void)startLoading {
    NSMutableURLRequest *req = [self.request mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:@"NAHandled" inRequest:req];

    NSHTTPURLResponse *resp =
        [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
                                    statusCode:204
                                   HTTPVersion:@"HTTP/1.1"
                                  headerFields:@{@"Content-Length": @"0"}];
    [self.client URLProtocol:self didReceiveResponse:resp cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[NSData data]];
    [self.client URLProtocolDidFinishLoading:self];
    NSLog(@"[NoAds] 拦截 %@", self.request.URL.host);
}

- (void)stopLoading { }
@end

#pragma mark - 4. JSON 过滤：服务端下发的 sponsor 广告实体

static IMP gOrigJSON = NULL;

static BOOL NAIsAdDict(NSDictionary *d) {
    if (![d isKindOfClass:[NSDictionary class]]) return NO;
    static NSArray *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"sponsorInfo", @"sponsorCard", @"sponsorType", @"adInfo", @"adId",
                 @"adMaterial", @"isAd", @"adLog", @"adTrackInfo"];
    });
    for (NSString *k in keys) if (d[k]) return YES;

    id et = d[@"entityType"];
    if ([et isKindOfClass:[NSString class]]) {
        NSString *s = [(NSString *)et lowercaseString];
        if ([s containsString:@"sponsor"] || [s containsString:@"advert"]) return YES;
        if ([s isEqualToString:@"ad"] || [s hasPrefix:@"ad_"]) return YES;
    }
    id tpl = d[@"entityTemplate"];
    if ([tpl isKindOfClass:[NSString class]] &&
        [[(NSString *)tpl lowercaseString] containsString:@"sponsor"]) return YES;
    return NO;
}

static id NAFilterJSON(id obj) {
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:[obj count]];
        for (id v in (NSArray *)obj) {
            if ([v isKindOfClass:[NSDictionary class]] && NAIsAdDict(v)) continue;
            id f = NAFilterJSON(v);
            if (f) [out addObject:f];
        }
        return out;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:[obj count]];
        [(NSDictionary *)obj enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
            id f = NAFilterJSON(v);
            if (f) out[k] = f;
        }];
        return out;
    }
    return obj;
}

static id NAJSONObjectWithData(id self, SEL _cmd, NSData *data, NSJSONReadingOptions opt, NSError **err) {
    id obj = ((id (*)(id, SEL, NSData *, NSJSONReadingOptions, NSError **))gOrigJSON)(self, _cmd, data, opt, err);
    if (!NAEnabled() || !obj) return obj;

    static NSData *m1, *m2;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m1 = [@"sponsor" dataUsingEncoding:NSUTF8StringEncoding];
        m2 = [@"adInfo" dataUsingEncoding:NSUTF8StringEncoding];
    });
    NSRange full = NSMakeRange(0, data.length);
    BOOL maybe = [data rangeOfData:m1 options:0 range:full].location != NSNotFound ||
                 [data rangeOfData:m2 options:0 range:full].location != NSNotFound;
    if (!maybe) return obj;
    return NAFilterJSON(obj);
}

#pragma mark - 5. 遥测 SDK / IDFA

static void NAHookTelemetry(void) {
    Class UMC = NAClass("UMConfigure");
    if (UMC) {
        NAHookClass(UMC, @selector(initWithAppkey:channel:), (IMP)NA_zero2, "v@:@@");
        NAHookClass(UMC, @selector(setAnalyticsEnabled:), (IMP)NA_zero1, "v@:B");
        NSLog(@"[NoAds] 友盟统计已关闭");
    }
    Class MC = NAClass("MobClick");
    if (MC) {
        NAHookClass(MC, @selector(startSession:), (IMP)NA_zero1, "v@:@");
        NAHookClass(MC, @selector(event:), (IMP)NA_zero1, "v@:@");
        NAHookClass(MC, @selector(event:label:), (IMP)NA_zero2, "v@:@@");
    }
    Class BL = NAClass("Bugly");
    if (BL) {
        NAHookClass(BL, @selector(startWithAppId:), (IMP)NA_zero1, "v@:@");
        NAHookClass(BL, @selector(startWithAppId:config:), (IMP)NA_zero2, "v@:@@");
        NAHookClass(BL, @selector(startWithConfig:), (IMP)NA_zero1, "v@:@");
        NAHookClass(BL, @selector(reportException:), (IMP)NA_zero1, "v@:@");
        NAHookClass(BL, @selector(reportError:), (IMP)NA_zero1, "v@:@");
        NSLog(@"[NoAds] Bugly 已关闭");
    }

    Class ASIM = NAClass("ASIdentifierManager");
    if (ASIM) {
        Method m = class_getInstanceMethod(ASIM, @selector(advertisingIdentifier));
        if (m) method_setImplementation(m, imp_implementationWithBlock(^id(id self) {
            return [[NSUUID alloc] initWithUUIDString:@"00000000-0000-0000-0000-000000000000"];
        }));
        Method m2 = class_getInstanceMethod(ASIM, @selector(isAdvertisingTrackingEnabled));
        if (m2) method_setImplementation(m2, imp_implementationWithBlock(^BOOL(id self) { return NO; }));
    }
}

#pragma mark - entry

__attribute__((constructor))
static void NoAdsInit(void) {
    @autoreleasepool {
        NSLog(@"[NoAds] loaded (enabled=%d)", NAEnabled());
        if (!NAEnabled()) return;

        [NSURLProtocol registerClass:[NABlockProtocol class]];

        Method jm = class_getClassMethod([NSJSONSerialization class], @selector(JSONObjectWithData:options:error:));
        if (jm) {
            gOrigJSON = method_getImplementation(jm);
            method_setImplementation(jm, (IMP)NAJSONObjectWithData);
        }

        NAHookAds();
        NAHookTelemetry();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NAHookAds();
        });
    }
}
