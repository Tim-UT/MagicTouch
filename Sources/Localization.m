#import "Localization.h"

NSString *const InterfaceLanguageKey = @"interfaceLanguage";

static NSBundle *resourceBundle(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    if ([bundle URLForResource:@"zh-Hans" withExtension:@"lproj"]) return bundle;

    // The calibration executable runs from Contents/Helpers inside the app bundle.
    NSURL *url = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments.firstObject];
    for (NSUInteger level = 0; level < 3; ++level) {
        url = url.URLByDeletingLastPathComponent;
    }
    return [NSBundle bundleWithURL:url] ?: bundle;
}

NSString *CurrentInterfaceLanguage(void) {
    NSString *preference = [NSUserDefaults.standardUserDefaults stringForKey:InterfaceLanguageKey];
    if ([preference isEqualToString:@"en"] || [preference isEqualToString:@"zh-Hans"])
        return preference;
    return [NSLocale.preferredLanguages.firstObject.lowercaseString hasPrefix:@"zh"] ? @"zh-Hans" : @"en";
}

static NSDictionary<NSString *, NSString *> *chineseStrings(void) {
    static NSDictionary *strings;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [resourceBundle() URLForResource:@"Localizable" withExtension:@"strings"
                                        subdirectory:nil localization:@"zh-Hans"];
        strings = url ? [NSDictionary dictionaryWithContentsOfURL:url error:nil] : @{};
    });
    return strings;
}

NSString *L(NSString *english) {
    if ([CurrentInterfaceLanguage() isEqualToString:@"zh-Hans"])
        return chineseStrings()[english] ?: english;
    return english;
}

NSString *LocalizedStoredTitle(NSString *title) {
    static NSDictionary<NSString *, NSString *> *toEnglish;
    static NSDictionary<NSString *, NSString *> *toChinese;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *english = [NSMutableDictionary dictionary];
        NSMutableDictionary *chinese = [NSMutableDictionary dictionary];
        [chineseStrings() enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
            english[value] = key;
        }];
        NSURL *url = [resourceBundle() URLForResource:@"Shortcuts" withExtension:@"tsv"];
        NSString *tsv = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] : nil;
        for (NSString *line in [tsv componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if ([line hasPrefix:@"#"]) continue;
            NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
            if (fields.count != 4) continue;
            english[fields[2]] = fields[1];
            chinese[fields[1]] = fields[2];
        }
        toEnglish = [english copy];
        toChinese = [chinese copy];
    });

    if ([CurrentInterfaceLanguage() isEqualToString:@"zh-Hans"])
        return toChinese[title] ?: L(title);
    return toEnglish[title] ?: title;
}
