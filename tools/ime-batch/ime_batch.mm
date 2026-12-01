// 整句批跑 CLI（macOS，链接 librime macOS 切片；设备 .a 不动）。
// 复用 Keyboard/RimeProbe.mm 的 RimeKb* 真引擎接口，喂拼音、出 top1/候选，写 TSV。
#import <Foundation/Foundation.h>
#import "RimeProbe.h"

static void copyYaml(NSString *src, NSString *dst) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray<NSString *> *names = @[@"default.yaml", @"pinyin_simp.schema.yaml", @"pinyin_simp.dict.yaml",
                                   @"key_bindings.yaml", @"punctuation.yaml", @"symbols.yaml"];
    for (NSString *n in names) {
        NSString *s = [src stringByAppendingPathComponent:n];
        if ([fm fileExistsAtPath:s]) {
            NSString *d = [dst stringByAppendingPathComponent:n];
            [fm removeItemAtPath:d error:nil];
            [fm copyItemAtPath:s toPath:d error:nil];
        }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 4) {
            fprintf(stderr, "usage: ime_batch <srcResDir> <workDir> <out.tsv> [pinyin...]\n");
            return 2;
        }
        NSString *src = [NSString stringWithUTF8String:argv[1]];
        NSString *work = [NSString stringWithUTF8String:argv[2]];
        NSString *outPath = [NSString stringWithUTF8String:argv[3]];
        NSString *shared = [work stringByAppendingPathComponent:@"shared"];
        NSString *user = [work stringByAppendingPathComponent:@"user"];
        copyYaml(src, shared);

        BOOL ok = RimeKbInit(shared, user);
        NSMutableString *out = [NSMutableString string];
        const char *hdr = getenv("TSV_HEADER");
        if (hdr) { [out appendFormat:@"%s\n", hdr]; }
        if (!ok) {
            [out appendString:@"#INIT_FAILED\n"];
            [out writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            printf("%s", [out UTF8String]);
            return 1;
        }
        for (int i = 4; i < argc; i++) {
            NSString *py = [NSString stringWithUTF8String:argv[i]];
            RimeKbReset();
            NSArray<NSString *> *cands = @[];
            for (NSUInteger k = 0; k < py.length; k++) {
                unichar c = [py characterAtIndex:k];
                cands = RimeKbInput((int)c);
            }
            NSString *top1 = (cands.count > 0) ? cands[0] : @"";
            NSString *joined = [cands componentsJoinedByString:@"|"];
            [out appendFormat:@"%@\t%@\t%lu\t%@\n", py, top1, (unsigned long)cands.count, joined];
        }
        [out writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        printf("%s", [out UTF8String]);
        return 0;
    }
}
