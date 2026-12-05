#import "RimeProbe.h"
#include <rime_api.h>
#include <string.h>
#import <CommonCrypto/CommonDigest.h>

NSString *RimeProbeVersion(void) {
    RimeApi *api = rime_get_api();
    if (!api) { return @"librime: rime_get_api() == NULL锛堟湭閾炬帴鎴愬姛锛?; }
    const char *ver = api->get_version ? api->get_version() : "?";
    return [NSString stringWithFormat:@"librime 宸查摼鎺?路 version=%s", ver ? ver : "?"];
}

/// 璁＄畻鏂囦欢鐨?SHA-256锛堝崄鍏繘鍒跺皬鍐欙級銆傜敤浜庛€屾寜鍐呭銆嶅垽鏂瘝搴撴槸鍚﹂渶瑕侀噸鎷?閲嶉儴缃层€?static NSString *KBSHA256File(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d) { return @""; }
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, hash);
    NSMutableString *s = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) { [s appendFormat:@"%02x", hash[i]]; }
    return s;
}

/// 鍙栨枃浠?SHA-256 鍓?8 浣嶏紙鐢ㄤ簬閮ㄧ讲鐗堟湰鍙凤級锛涙枃浠剁己澶辫繑鍥炵┖涓层€?static NSString *KBSha8(NSString *path) {
    NSString *s = KBSHA256File(path);
    return s.length >= 8 ? [s substringToIndex:8] : s;
}

/// 浠庢墿灞?bundle 鍙栬祫婧愭枃浠讹紝澶嶅埗鍒板彲鍐?shared 鐩綍銆?static BOOL KBCopyResource(NSString *name, NSString *ext, NSString *dstDir) {
    NSString *p = [[NSBundle mainBundle] pathForResource:name ofType:ext];
    if (!p) { return NO; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dst = [dstDir stringByAppendingPathComponent:[p lastPathComponent]];
    [fm removeItemAtPath:dst error:nil];
    return [fm copyItemAtPath:p toPath:dst error:nil];
}

/// 浠呭綋鐩爣缂哄け鎴栥€屽唴瀹逛笉鍚岋紙SHA 涓嶄竴鑷达級銆嶆椂鎵嶅鍒躲€?/// 娉ㄦ剰锛氫笉鑳藉彧姣旀枃浠跺ぇ灏忊€斺€旀柊鏃ц瘝搴撳悓澶у皬浣嗗唴瀹逛笉鍚屼細婕忔嫹锛屽鑷存崲浜嗗簱鍗磋繕鏄棫鏁版嵁銆?static BOOL KBCopyIfNeeded(NSString *name, NSString *ext, NSString *dstDir) {
    NSString *p = [[NSBundle mainBundle] pathForResource:name ofType:ext];
    if (!p) { return NO; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dst = [dstDir stringByAppendingPathComponent:[p lastPathComponent]];
    if ([fm fileExistsAtPath:dst]) {
        NSString *srcSha = KBSHA256File(p);
        NSString *dstSha = KBSHA256File(dst);
        if (srcSha.length > 0 && [srcSha isEqualToString:dstSha]) {
            return YES; // 鍐呭瀹屽叏涓€鑷达紝璺宠繃鎷疯礉
        }
    }
    [fm removeItemAtPath:dst error:nil];
    return [fm copyItemAtPath:p toPath:dst error:nil];
}

/// 娓呮帀鏃х殑閮ㄧ讲缂栬瘧浜х墿锛坆uild/staging 鐩綍涓嬬殑 *.prism.bin/*.table.bin 绛夛級銆?/// 鏀归儴缃茬増鏈椂蹇呴』娓咃紝鍚﹀垯 marker 鍙樹簡浣嗘棫 bin 浠嶅湪锛屽閲忕淮鎶ゅ彲鑳戒笉閲嶅缓銆?static void KBClearRimeBuild(NSString *dir) {
    NSFileManager *fm = [NSFileManager defaultManager];
    // 1) 鏃ч儴缃茬紪璇戜骇鐗╋紙build/staging锛?    NSArray<NSString *> *subdirs = @[@"build", @"staging"];
    for (NSString *sd in subdirs) {
        NSString *d = [dir stringByAppendingPathComponent:sd];
        [fm removeItemAtPath:d error:nil];
    }
    // 2) 瀛︿範缂撳瓨 userdb锛? .userdb / userdb锛夆€斺€旈伩鍏嶅巻鍙查€変腑鎶婁綆棰戣瘝缃《閫犳垚鍋囨€ф帓搴?    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *it in items) {
        if ([it hasSuffix:@".userdb"] || [it isEqualToString:@"userdb"]) {
            [fm removeItemAtPath:[dir stringByAppendingPathComponent:it] error:nil];
        }
    }
}

/// 鏃ф帰閽堬紙鐙珛鍒濆鍖?+ 鎵撳嵃鍊欓€夛級锛屼繚鐣欏吋瀹癸紱B2 涓荤敤 RimeKb*銆?NSString *RimeProbeType(NSString *sharedDir, NSString *userDir) {
    RimeApi *api = rime_get_api();
    if (!api) { return @"librime: rime_get_api() == NULL"; }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:sharedDir withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:userDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray<NSString *> *yml = @[@"default", @"pinyin_simp.schema", @"pinyin_simp.dict",
                                 @"key_bindings", @"punctuation", @"symbols"];
    int copied = 0;
    for (NSString *n in yml) { if (KBCopyResource(n, @"yaml", sharedDir)) { copied++; } }
    RimeTraits traits; memset(&traits, 0, sizeof(traits));
    traits.data_size = (int)sizeof(RimeTraits);
    traits.shared_data_dir = [sharedDir UTF8String];
    traits.user_data_dir = [userDir UTF8String];
    traits.log_dir = ""; traits.app_name = "KBSpike"; traits.min_log_level = 0;
    api->setup(&traits); api->initialize(&traits);
    api->start_maintenance(1); api->join_maintenance_thread();
    RimeSessionId sid = api->create_session();
    if (sid) { api->select_schema(sid, "pinyin_simp"); }
    return [NSString stringWithFormat:@"librime 閮ㄧ讲瀹屾垚(澶嶅埗%d/6) 路 session=%llu", copied, (unsigned long long)sid];
}

// ===================== B2 鐪熷紩鎿?=====================
static RimeApi *g_api = NULL;
static RimeSessionId g_sid = 0;

BOOL RimeKbInit(NSString *sharedDir, NSString *userDir) {
    if (g_api && g_sid) { return YES; }
    RimeApi *api = rime_get_api();
    if (!api) { return NO; }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:sharedDir withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:userDir withIntermediateDirectories:YES attributes:nil error:nil];
    // 娓呯敤鎴峰涔犵紦瀛橈紙userdb锛夛細鍘嗗彶閫夎繃銆屽啀銆嶇瓑浼氳 Rime 瀛︿範骞剁疆椤讹紝瀵艰嚧鍚岄煶瀛楀€欓€夋紓绉汇€?    // 姣忔鍒濆鍖栭兘娓咃紙鏈骇鍝佷笉闇€瑕佺敤鎴疯瘝瀛︿範锛屼繚璇佹帓搴忓彧鐢遍殢鍖呰瘝鍏告潈閲嶅喅瀹氾級銆?    {
        NSArray<NSString *> *uditems = [fm contentsOfDirectoryAtPath:userDir error:nil];
        for (NSString *it in uditems) {
            if ([it hasSuffix:@".userdb"] || [it isEqualToString:@"userdb"]) {
                [fm removeItemAtPath:[userDir stringByAppendingPathComponent:it] error:nil];
            }
        }
    }
    // 閰嶇疆/璇嶅簱锛氫粎鍦ㄧ己澶辨垨鍐呭涓嶅悓锛圫HA 涓嶄竴鑷达級鏃跺鍒讹紙涓€娆℃嫹璐濓紝涔嬪悗璺宠繃锛夈€?    NSArray<NSString *> *yml = @[@"default", @"pinyin_simp.schema", @"pinyin_simp.dict",
                                 @"key_bindings", @"punctuation", @"symbols"];
    for (NSString *n in yml) { KBCopyIfNeeded(n, @"yaml", sharedDir); }

    // 閮ㄧ讲鐗堟湰鍙风粦瀹氥€岃瘝鍏?+ default.yaml + schema銆嶄笁鑰呯殑 SHA锛氫换涓€鍙樻洿锛堝惈 page_size 绛?    // 閮ㄧ讲鏈熼厤缃級閮戒細鍙樼増鏈紝寮哄埗閲嶉儴缃测€斺€旈伩鍏嶅彧鏀?default.yaml锛堝 page_size锛変絾涓嶉噸缂栬瘧鑰岀櫧鏀广€?    NSString *dictPath = [sharedDir stringByAppendingPathComponent:@"pinyin_simp.dict.yaml"];
    NSString *defPath = [sharedDir stringByAppendingPathComponent:@"default.yaml"];
    NSString *schemaPath = [sharedDir stringByAppendingPathComponent:@"pinyin_simp.schema.yaml"];
    NSString *deployVer = [NSString stringWithFormat:@"v4-%@-%@-%@",
                           KBSha8(dictPath), KBSha8(defPath), KBSha8(schemaPath)];

    RimeTraits traits; memset(&traits, 0, sizeof(traits));
    traits.data_size = (int)sizeof(RimeTraits);
    traits.shared_data_dir = [sharedDir UTF8String];
    traits.user_data_dir = [userDir UTF8String];
    traits.log_dir = ""; traits.app_name = "KBSpike"; traits.min_log_level = 0;
    api->setup(&traits);
    api->initialize(&traits);

    // 涓€娆℃€ч儴缃诧細浠呭綋銆岀増鏈爣璁般€嶇己澶?涓嶇锛堝惈璇嶅簱鍐呭鍙樹簡锛夋椂鎵嶉噸缂栬瘧璇嶅吀銆?    NSString *marker = [userDir stringByAppendingPathComponent:@".kb_rime_deploy.ok"];
    NSString *doneVer = [NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil];
    BOOL needDeploy = ![doneVer isEqualToString:deployVer];
    if (needDeploy) {
        KBClearRimeBuild(sharedDir);
        KBClearRimeBuild(userDir);
        api->start_maintenance(1);
        api->join_maintenance_thread();
        [deployVer writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }

    RimeSessionId sid = api->create_session();
    if (!sid && !needDeploy) {
        // 鏍囪鍦ㄤ絾鍔犺浇澶辫触锛堝 build 鐩綍涓㈠け锛夆啋 娓呮棫 build 鍚庡厹搴曢噸閮ㄧ讲涓€娆°€?        KBClearRimeBuild(sharedDir);
        KBClearRimeBuild(userDir);
        api->start_maintenance(1);
        api->join_maintenance_thread();
        [deployVer writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
        sid = api->create_session();
    }
    if (!sid) { return NO; }
    api->select_schema(sid, "pinyin_simp");
    g_api = api; g_sid = sid;
    return YES;
}

void RimeKbReset(void) {
    if (!g_api || !g_sid) { return; }
    g_api->destroy_session(g_sid);
    g_sid = g_api->create_session();
    if (g_sid) { g_api->select_schema(g_sid, "pinyin_simp"); }
}

NSArray<NSString *> *RimeKbInput(int keyCode) {
    if (!g_api || !g_sid) { return @[]; }
    g_api->process_key(g_sid, keyCode, 0);
    NSMutableArray<NSString *> *a = [NSMutableArray array];
    RIME_STRUCT(RimeContext, ctx);
    if (g_api->get_context(g_sid, &ctx) && ctx.menu.num_candidates > 0) {
        int n = ctx.menu.num_candidates < 30 ? ctx.menu.num_candidates : 30;
        for (int i = 0; i < n; i++) {
            const char *tx = ctx.menu.candidates[i].text;
            if (tx) {
                NSString *s = [NSString stringWithUTF8String:tx];
                if (s && s.length) { [a addObject:s]; }
            }
        }
    }
    g_api->free_context(&ctx);
    return a;
}

NSString * _Nullable RimeKbSelect(int index) {
    if (!g_api || !g_sid) { return nil; }
    if (!g_api->select_candidate(g_sid, (size_t)index)) { return nil; }
    RIME_STRUCT(RimeCommit, commit);
    NSString *out = nil;
    if (g_api->get_commit(g_sid, &commit) && commit.text) {
        out = [NSString stringWithUTF8String:commit.text];
    }
    g_api->free_commit(&commit);
    return out;
}

// append: continuation support - read remaining composition after selecting a candidate
NSString *RimeKbPreedit(void) {
    if (!g_api || !g_sid) { return @""; }
    RIME_STRUCT(RimeContext, ctx);
    NSString *out = @"";
    if (g_api->get_context(g_sid, &ctx)) {
        if (ctx.composition.preedit) {
            NSString *s = [NSString stringWithUTF8String:ctx.composition.preedit];
            if (s) { out = s; }
        }
    }
    g_api->free_context(&ctx);
    return out;
}

NSArray<NSString *> *RimeKbCandidates(void) {
    if (!g_api || !g_sid) { return @[]; }
    NSMutableArray<NSString *> *a = [NSMutableArray array];
    RIME_STRUCT(RimeContext, ctx);
    if (g_api->get_context(g_sid, &ctx) && ctx.menu.num_candidates > 0) {
        int n = ctx.menu.num_candidates < 30 ? ctx.menu.num_candidates : 30;
        for (int i = 0; i < n; i++) {
            const char *tx = ctx.menu.candidates[i].text;
            if (tx) { NSString *s = [NSString stringWithUTF8String:tx]; if (s && s.length) { [a addObject:s]; } }
        }
    }
    g_api->free_context(&ctx);
    return a;
}
