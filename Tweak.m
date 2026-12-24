// VidWave Sign-In - logowanie do VidWave w starej apce YouTube od Google (com.google.ios.youtube)
// i wysylanie filmow z YouTube Capture (com.google.ios.capture)
// apka chce gadac z Google, a my ja podpinamy pod gdata.vidwave.me. reszte robi serwer
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <stdio.h>
#import <string.h>
#import <substrate.h>

static NSString *const VWHost = @"gdata.vidwave.me";
// https tylko jak ktos to wlaczy, bo stary iOS nie zna naszego certyfikatu (gdata.vidwave.me/cert)
static NSString *VWOrigin = @"http://gdata.vidwave.me";

#define SEND(type, ...) ((type (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)

// kazda wersja apki ma co innego, wiec hookujemy tylko to co jest
static BOOL VWHook(Class cls, SEL sel, IMP replacement, IMP *original) {
    if (!cls || !class_getInstanceMethod(cls, sel)) {
        return NO;
    }
    MSHookMessageEx(cls, sel, replacement, original);
    return YES;
}

// bez rangeOfString: i bez @try, bo na armv7 to sie kurwa nie linkuje
static BOOL VWContains(NSString *string, const char *part) {
    const char *text = [string isKindOfClass:[NSString class]] ? [string UTF8String] : NULL;
    return text && strcasestr(text, part) != NULL;
}

#pragma mark Switches

// przelaczniki z Ustawien telefonu (layout/.../VidWaveSignIn.plist).
// czytane raz na starcie, wiec po zmianie trzeba ubic apke
static BOOL ourSuggestions = YES;
static BOOL ourPages = YES;

// jak nikt nic nie klikal, to pliku jeszcze nie ma
static BOOL VWSwitch(NSString *key, BOOL normally) {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/me.vidwave.signin.plist"];
    id value = [prefs objectForKey:key];
    return value ? [value boolValue] : normally;
}

#pragma mark Addresses

// regulamin, prywatnosc i pomoc -> nasze strony. patrzymy tylko na host i sciezke,
// zeby szukanie slowa "help" dalej bylo szukaniem
static NSString *VWPage(NSString *string) {
    if (!ourPages) {
        return nil;
    }
    NSArray *halves = [string componentsSeparatedByString:@"://"];
    if ([halves count] < 2 || ![[halves objectAtIndex:0] hasPrefix:@"http"]) {
        return nil;
    }
    NSString *address = [[[halves objectAtIndex:1] componentsSeparatedByString:@"?"] objectAtIndex:0];
    NSString *host = [[address componentsSeparatedByString:@"/"] objectAtIndex:0];
    if (!VWContains(host, "google.") && !VWContains(host, "youtube.")) {
        return nil;
    }
    if (VWContains(host, "gdata.") || VWContains(host, "accounts.") || VWContains(host, "vidwave.")
        || VWContains(address, "/gwt/") || VWContains(address, "license")) {
        return nil;
    }
    const char *page = NULL;
    if (VWContains(address, "privacy")) {
        page = "privacy";
    } else if (VWContains(address, "/terms") || VWContains(address, "/tos")) {
        page = "terms";
    } else if (VWContains(host, "support.") || VWContains(address, "/support") || VWContains(address, "/help")) {
        page = "help";
    }
    return page ? [NSString stringWithFormat:@"%@/app/%s", VWOrigin, page] : nil;
}

// ustawienia otwieraja strony przez google.com/gwt/x?u=ADRES, a to juz dawno nie zyje.
// wyciagamy sam adres
static NSString *VWUnwrap(NSString *string) {
    NSArray *parts = [string componentsSeparatedByString:@"?"];
    if ([parts count] < 2) {
        return nil;
    }
    NSString *query = [[parts subarrayWithRange:NSMakeRange(1, [parts count] - 1)] componentsJoinedByString:@"?"];
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        if (![pair hasPrefix:@"u="]) {
            continue;
        }
        NSString *target = [[pair substringFromIndex:2] stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        if (![target length]) {
            return nil;
        }
        if (!VWContains(target, "://")) {
            target = [@"http://" stringByAppendingString:target];
        }
        return VWPage(target) ?: target;
    }
    return nil;
}

// zwykle po http, bo stary iOS bez certyfikatu nie wejdzie na https.
// dlatego logowanie jest tylko na haslo do aplikacji, nie na to glowne
static NSString *VWRewrite(NSString *string) {
    if (!VWContains(string, "google") && !VWContains(string, "youtube.com")) {
        return string;
    }
    if (VWContains(string, "/gwt/")) {
        return VWUnwrap(string) ?: string;
    }
    NSString *page = VWPage(string);
    if (page) {
        return page;
    }
    if (!ourSuggestions && VWContains(string, "suggestqueries.")) {
        return string;
    }
    static NSArray *prefixes = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        prefixes = [[NSArray alloc] initWithObjects:@"accounts.google.com/o/oauth2/",
            @"www.googleapis.com/oauth2/", @"www.googleapis.com/userinfo/",
            @"www.google.com/youtube/accounts/", @"www.google.com/accounts/", @"gdata.youtube.com/",
            // podpowiedzi pod wyszukiwarka, inaczej kazda literka leci do google
            @"suggestqueries.google.com/complete/",
            // od 2.1 apka tu pyta o adres filmu, starsze maja go od razu na liscie
            @"youtubei.googleapis.com/youtubei/", @"www.googleapis.com/youtubei/", @"www.youtube.com/youtubei/", nil];
    });
    NSString *rest = nil;
    if ([string hasPrefix:@"https://"]) {
        rest = [string substringFromIndex:8];
    } else if ([string hasPrefix:@"http://"]) {
        rest = [string substringFromIndex:7];
    }
    if (!rest) {
        return string;
    }
    // filmy z Capture zawsze po https, nawet jak przelacznik jest wylaczony.
    // bez certyfikatu nie pojdzie i tak ma byc
    if ([rest hasPrefix:@"uploads.gdata.youtube.com/"]) {
        return [@"https://gdata.vidwave.me" stringByAppendingString:[rest substringFromIndex:25]];
    }
    for (NSString *prefix in prefixes) {
        if ([rest hasPrefix:prefix]) {
            NSUInteger slash = 0;
            while ([rest characterAtIndex:slash] != '/') { slash++; }
            return [VWOrigin stringByAppendingString:[rest substringFromIndex:slash]];
        }
    }
    return string;
}

static id (*oURL)(id, SEL, NSString *);
static id hURL(id self, SEL _cmd, NSString *string) {
    return oURL(self, _cmd, VWRewrite(string));
}

static id (*oURLBase)(id, SEL, NSString *, NSURL *);
static id hURLBase(id self, SEL _cmd, NSString *string, NSURL *base) {
    return oURLBase(self, _cmd, VWRewrite(string), base);
}

static id (*oInit)(id, SEL, NSString *);
static id hInit(id self, SEL _cmd, NSString *string) {
    return oInit(self, _cmd, VWRewrite(string));
}

static id (*oInitBase)(id, SEL, NSString *, NSURL *);
static id hInitBase(id self, SEL _cmd, NSString *string, NSURL *base) {
    return oInitBase(self, _cmd, VWRewrite(string), base);
}

// ostatnia deska ratunku, bo niektore adresy omijaja hooki wyzej
static void (*oLoad)(id, SEL, NSURLRequest *);
static void hLoad(id self, SEL _cmd, NSURLRequest *request) {
    NSString *address = [[request URL] absoluteString];
    NSString *better = address ? VWRewrite(address) : nil;
    if (better && ![better isEqualToString:address]) {
        NSURL *url = [NSURL URLWithString:better];
        if (url) {
            NSMutableURLRequest *direct = [[request mutableCopy] autorelease];
            [direct setURL:url];
            request = direct;
        }
    }
    oLoad(self, _cmd, request);
}

// to samo jak cos leci do Safari
static BOOL (*oOpen)(id, SEL, NSURL *);
static BOOL hOpen(id self, SEL _cmd, NSURL *url) {
    NSString *address = [url absoluteString];
    NSString *better = address ? VWRewrite(address) : nil;
    return oOpen(self, _cmd, better && ![better isEqualToString:address] ? [NSURL URLWithString:better] : url);
}

#pragma mark Sign-in page

static NSString *VWCode(NSURL *url) {
    if (![[url host] isEqualToString:VWHost] || ![[url path] isEqualToString:@"/o/oauth2/done"]) {
        return nil;
    }
    for (NSString *pair in [[url query] componentsSeparatedByString:@"&"]) {
        if ([pair hasPrefix:@"code="] && [pair length] > 5) {
            return [pair substringFromIndex:5];
        }
    }
    return nil;
}

// 1.2-2.0 same biora kod z tytulu strony ("Success code=...") i same zamykaja okno.
// jak po 4 sekundach dalej nic, to podajemy im kod do reki
static void VWHandOver(id controller, id signIn, id auth, NSString *code) {
    if ([signIn respondsToSelector:@selector(hasHandledCallback)]
        && SEND(BOOL)(signIn, @selector(hasHandledCallback))) {
        return;
    }
    if (![controller respondsToSelector:@selector(isViewLoaded)] || ![controller isViewLoaded]
        || ![[controller view] window]) {
        return;
    }
    NSLog(@"[VidWave] the app did not take the code from the title, handing it over");
    SEND(void, id)(auth, @selector(setKeysForResponseDictionary:),
        [NSDictionary dictionaryWithObject:code forKey:@"code"]);
    SEND(void)(signIn, @selector(authCodeObtained));
}

// strona skonczyla i mamy kod. apka sama wymieni go na token
static BOOL (*oStart)(id, SEL, UIWebView *, NSURLRequest *, NSInteger);
static BOOL hStart(id self, SEL _cmd, UIWebView *webView, NSURLRequest *request, NSInteger type) {
    NSString *code = VWCode([request URL]);
    id signIn = code && [self respondsToSelector:@selector(signIn)] ? SEND(id)(self, @selector(signIn)) : nil;
    SEL next = NULL;
    if ([signIn respondsToSelector:@selector(authCodeObtained)]) {
        next = @selector(authCodeObtained);
    } else if ([signIn respondsToSelector:@selector(handleCallbackReached)]) { // 1.0 i 1.1
        next = @selector(handleCallbackReached);
    }
    id auth = next && [signIn respondsToSelector:@selector(authentication)]
        ? SEND(id)(signIn, @selector(authentication)) : nil;
    if ([auth respondsToSelector:@selector(setKeysForResponseDictionary:)] && next == @selector(authCodeObtained)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(),
            ^{ VWHandOver(self, signIn, auth, code); });
        return oStart(self, _cmd, webView, request, type);
    }
    if ([auth respondsToSelector:@selector(setKeysForResponseDictionary:)]) {
        NSLog(@"[VidWave] signed in on the page, asking for a token");
        SEND(void, id)(auth, @selector(setKeysForResponseDictionary:),
            [NSDictionary dictionaryWithObject:code forKey:@"code"]);
        SEND(void)(signIn, next);
        return NO;
    }
    return oStart(self, _cmd, webView, request, type);
}

// biblioteka OAuth nie wysle tokenu po http, dopoki jej sie nie powie ze moze
static BOOL (*oAll)(id, SEL);
static BOOL hAll(id self, SEL _cmd) {
    return YES;
}

static BOOL (*oAllSSO)(id, SEL);
static BOOL hAllSSO(id self, SEL _cmd) {
    return YES;
}

#pragma mark YouTube 2.0 (SSO library)

// 2.0 najpierw pyta Google jaka strone pokazac. zawsze nasza (2 = w srodku apki)
static void (*oAdvice)(id, SEL, id, void (^)(id, NSError *));
static void hAdvice(id self, SEL _cmd, id again, void (^callback)(id, NSError *)) {
    Class cls = objc_getClass("SSOAuthAdvice");
    id advice = nil;
    // setValue na polu ktorego nie ma = crash, wiec najpierw sprawdzamy
    if (class_getInstanceVariable(cls, "_URI") && class_getInstanceVariable(cls, "_adviceCode")
        && class_getInstanceVariable(cls, "_clientState")) {
        // ta klasa ma wlasny init, chyba tylko po to zeby go zablokowac.
        // bierzemy ten z NSObject
        id (*plainInit)(id, SEL) = (id (*)(id, SEL))class_getMethodImplementation([NSObject class], @selector(init));
        advice = [plainInit([cls alloc], @selector(init)) autorelease];
        NSLog(@"[VidWave] 2.0 sign-in: opening our page");
        [advice setValue:[NSURL URLWithString:[VWOrigin stringByAppendingString:@"/o/oauth2/auth"]] forKey:@"URI"];
        [advice setValue:[NSNumber numberWithInt:2] forKey:@"adviceCode"];
        [advice setValue:@"vidwave" forKey:@"clientState"];
        // oryginal tez to zapisuje, wiec robimy tak samo
        Class keychain = objc_getClass("SSOKeychain");
        if ([keychain respondsToSelector:@selector(setAuthAdviceState:error:)]) {
            SEND(BOOL, id, NSError **)(keychain, @selector(setAuthAdviceState:error:), @"vidwave", NULL);
        }
    }
    if (advice && callback) {
        callback(advice, nil);
        return;
    }
    oAdvice(self, _cmd, again, callback);
}

// 2.0 chce osobny token do kazdej uslugi. u nas jeden jest do wszystkiego
static void (*oAuthorize)(id, SEL, NSMutableURLRequest *, id, id, SEL);
static void hAuthorize(id self, SEL _cmd, NSMutableURLRequest *request, id handler, id delegate, SEL selector) {
    Class cls = objc_getClass("AuthorizerCallback");
    SEL make = @selector(callbackWithRequest:handler:delegate:selector:thread:);
    id identity = [self respondsToSelector:@selector(identity)] ? SEND(id)(self, @selector(identity)) : nil;
    id auth = [identity respondsToSelector:@selector(auth)] ? SEND(id)(identity, @selector(auth)) : nil;
    NSString *token = [auth respondsToSelector:@selector(accessToken)] ? SEND(id)(auth, @selector(accessToken)) : nil;
    BOOL ours = [[[request URL] host] isEqualToString:VWHost];
    if (ours && [token length] && [cls respondsToSelector:make]
        && [self respondsToSelector:@selector(invokeCallback:)]) {
        [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
        id callback = SEND(id, id, id, id, SEL, id)(cls, make, request, handler, delegate, selector,
            [NSThread currentThread]);
        SEND(void, id)(self, @selector(invokeCallback:), callback);
        return;
    }
    oAuthorize(self, _cmd, request, handler, delegate, selector);
}

#pragma mark Settings

// linki w ustawieniach
static id hTerms(id self, SEL _cmd) {
    return [NSURL URLWithString:[VWOrigin stringByAppendingString:@"/app/terms"]];
}

static id hPrivacy(id self, SEL _cmd) {
    return [NSURL URLWithString:[VWOrigin stringByAppendingString:@"/app/privacy"]];
}

static id hHelp(id self, SEL _cmd) {
    return [NSURL URLWithString:[VWOrigin stringByAppendingString:@"/app/help"]];
}

// oczywiscie w kazdej wersji ta klasa nazywa sie inaczej...
static int VWSettings(void) {
    static IMP original[2][3];
    static const char *const names[2] = {"YTSettingsViewController", "YTSettingsTableController"};
    int links = 0;
    for (int i = 0; i < 2; i++) {
        Class settings = objc_getClass(names[i]);
        Class cls = settings ? object_getClass(settings) : Nil;
        links += VWHook(cls, @selector(termsOfServiceURL), (IMP)hTerms, &original[i][0])
            + VWHook(cls, @selector(privacyPolicyURL), (IMP)hPrivacy, &original[i][1])
            + VWHook(cls, @selector(helpURL), (IMP)hHelp, &original[i][2]);
    }
    return links;
}

#pragma mark Subscriptions

// apka pobiera subskrypcje raz i potem trzyma sie swojej kopii,
// wiec jak zasubskrybujesz na kompie, to na telefonie nie widac. gowno, ale da sie obejsc
static id guide = nil;
static CFAbsoluteTime guideLoaded = 0;

// do 1.2 pola to nazwa_, pozniej _nazwa
static id VWField(id object, const char *name) {
    char full[64];
    for (int i = 0; object && i < 2; i++) {
        snprintf(full, sizeof full, i ? "_%s" : "%s_", name);
        Ivar field = class_getInstanceVariable(object_getClass(object), full);
        if (field) {
            return object_getIvar(object, field);
        }
    }
    return nil;
}

static void (*oSubscriptions)(id, SEL, id, id, id);
static void hSubscriptions(id self, SEL _cmd, id request, id response, id error) {
    id cache = VWField(self, "subscriptionPageCache");
    if ([cache respondsToSelector:@selector(removeAllObjects)]) {
        SEND(void)(cache, @selector(removeAllObjects));
    }
    guideLoaded = CFAbsoluteTimeGetCurrent();
    oSubscriptions(self, _cmd, request, response, error);
}

static void (*oEntries)(id, SEL, id);
static void hEntries(id self, SEL _cmd, id entries) {
    if (guide != self) {
        [guide release];
        guide = [self retain];
    }
    oEntries(self, _cmd, entries);
}

// to samo co pociagniecie listy palcem. najwyzej co 30 sekund
// i dopiero jak apka sama ja raz pobrala
static void VWRefreshGuide(void) {
    if (!guide || !guideLoaded || CFAbsoluteTimeGetCurrent() - guideLoaded < 30) {
        return;
    }
    if ([guide respondsToSelector:@selector(showSignedInEntries)]
        && !SEND(BOOL)(guide, @selector(showSignedInEntries))) {
        return;
    }
    id table = VWField(guide, "guideTableView");
    if (!table || ![guide respondsToSelector:@selector(feedViewDidAskForRefresh:)]) {
        return;
    }
    guideLoaded = CFAbsoluteTimeGetCurrent();
    SEND(void, id)(guide, @selector(feedViewDidAskForRefresh:), table);
}

static void (*oMaximize)(id, SEL, id);
static void hMaximize(id self, SEL _cmd, id view) {
    oMaximize(self, _cmd, view);
    VWRefreshGuide();
}

static void VWForeground(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object,
    CFDictionaryRef info) {
    VWRefreshGuide();
}

#pragma mark TubeRepair

// TubeRepair podmienia okno logowania na "wpisz ten kod" od Google.
// ladujemy sie przed nim, zapamietujemy oryginal i oddajemy go na koniec
static Class popoverClass = Nil;
static IMP popoverOriginal = NULL;
#define VWPopover @selector(presentInPopoverFromRect:inView:permittedArrowDirections:resourceLoader:)

static void VWRemember(void) {
    popoverClass = objc_getClass("YTSignInPopoverController_iPhone");
    Method method = popoverClass ? class_getInstanceMethod(popoverClass, VWPopover) : NULL;
    if (!method) {
        return;
    }
    IMP imp = method_getImplementation(method);
    Dl_info info;
    if (dladdr((const void *)imp, &info) && info.dli_fname
        && [[NSString stringWithUTF8String:info.dli_fname] hasPrefix:[[NSBundle mainBundle] bundlePath]]) {
        popoverOriginal = imp;
    } else {
        NSLog(@"[VidWave] another tweak changed the sign-in window first");
    }
}

static void VWRestore(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object,
    CFDictionaryRef info) {
    Method method = popoverOriginal ? class_getInstanceMethod(popoverClass, VWPopover) : NULL;
    if (method && method_getImplementation(method) != popoverOriginal) {
        method_setImplementation(method, popoverOriginal);
        NSLog(@"[VidWave] sign-in window restored");
    }
}

// ktos nas wylaczyl albo ma w TubeRepair inny serwer niz nasz? to sie nie wpierdalamy
#pragma mark Capture

// Capture po wyslaniu daje do udostepnienia youtu.be/ID, a pod tym ID na youtube nic nie ma.
// raz to jest NSURL, raz moze byc zwykly tekst, wiec oddajemy to samo co przyszlo
static id VWShareLink(id link) {
    BOOL isURL = [link isKindOfClass:[NSURL class]];
    NSString *string = isURL ? [link absoluteString] : link;
    if (!VWContains(string, "youtu.be/")) {
        return link;
    }
    NSString *ours = [@"https://vidwave.me/watch?v=" stringByAppendingString:[string lastPathComponent]];
    return isURL ? (id)[NSURL URLWithString:ours] : (id)ours;
}

static id (*oVideoLink)(id, SEL);
static id hVideoLink(id self, SEL _cmd) {
    return VWShareLink(oVideoLink(self, _cmd));
}

static id (*oAssetLink)(id, SEL);
static id hAssetLink(id self, SEL _cmd) {
    return VWShareLink(oAssetLink(self, _cmd));
}

static id (*oManagerLink)(id, SEL, id);
static id hManagerLink(id self, SEL _cmd, id asset) {
    return VWShareLink(oManagerLink(self, _cmd, asset));
}

// google sie walnal: lista prywatnosci (i jakosci) jest z GOOCheckboxContentViewObject, a odznaczanie szuka
// GOOCheckboxCellObject. nic nie znajduje i ptaszki zostaja przy kazdej kliknietej opcji. no to odznaczamy sami
static void VWUncheck(id section) {
    NSArray *rows = nil;
    object_getInstanceVariable(section, "_viewObjects", (void **)&rows);
    if (![rows isKindOfClass:[NSArray class]]) {
        return;
    }
    for (id row in rows) {
        if ([row respondsToSelector:@selector(setChecked:)]) {
            SEND(void, BOOL)(row, @selector(setChecked:), NO);
        }
    }
}

static void (*oPrivacyRows)(id, SEL);
static void hPrivacyRows(id self, SEL _cmd) {
    oPrivacyRows(self, _cmd);
    VWUncheck(self);
}

static void (*oQualityRows)(id, SEL);
static void hQualityRows(id self, SEL _cmd) {
    oQualityRows(self, _cmd);
    VWUncheck(self);
}

static BOOL VWEnabled(void) {
    if (!VWSwitch(@"enabled", YES)) {
        return NO;
    }
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/bag.xml.tuberepairpreference.plist"];
    id server = [prefs objectForKey:@"URLEndpoint"];
    return ![server isKindOfClass:[NSString class]] || ![server length] || VWContains(server, "gdata.vidwave.me");
}

__attribute__((constructor)) static void VWLoad(void) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    if (VWEnabled()) {
        ourSuggestions = VWSwitch(@"suggestions", YES);
        ourPages = VWSwitch(@"pages", YES);
        if (VWSwitch(@"https", NO)) {
            VWOrigin = @"https://gdata.vidwave.me";
        }
        Class url = [NSURL class];
        VWHook(object_getClass(url), @selector(URLWithString:), (IMP)hURL, (IMP *)&oURL);
        VWHook(object_getClass(url), @selector(URLWithString:relativeToURL:), (IMP)hURLBase, (IMP *)&oURLBase);
        VWHook(url, @selector(initWithString:), (IMP)hInit, (IMP *)&oInit);
        VWHook(url, @selector(initWithString:relativeToURL:), (IMP)hInitBase, (IMP *)&oInitBase);
        VWHook([UIWebView class], @selector(loadRequest:), (IMP)hLoad, (IMP *)&oLoad);
        VWHook([UIApplication class], @selector(openURL:), (IMP)hOpen, (IMP *)&oOpen);
        BOOL page = VWHook(objc_getClass("GTMOAuth2ViewControllerTouch"),
            @selector(webView:shouldStartLoadWithRequest:navigationType:), (IMP)hStart, (IMP *)&oStart);
        BOOL all = VWHook(objc_getClass("GTMOAuth2Authentication"), @selector(shouldAuthorizeAllRequests),
            (IMP)hAll, (IMP *)&oAll);
        BOOL advice = objc_getClass("SSOAuthAdvice")
            && VWHook(objc_getClass("SSOIdentityPrivate"),
                @selector(requestAuthAdviceReauthenticating:callback:), (IMP)hAdvice, (IMP *)&oAdvice);
        BOOL sso = VWHook(objc_getClass("SSOAuthorizationImpl"),
            @selector(authorizeRequest:handler:delegate:didFinishSelector:), (IMP)hAuthorize, (IMP *)&oAuthorize);
        VWHook(objc_getClass("SSOAuthorizationImpl"), @selector(shouldAuthorizeAllRequests), (IMP)hAllSSO,
            (IMP *)&oAllSSO);
        int links = ourPages ? VWSettings() : 0;
        BOOL list = VWHook(objc_getClass("YTGDataService"),
            @selector(makeMySubscriptionsRequest:responseBlock:errorBlock:), (IMP)hSubscriptions, (IMP *)&oSubscriptions)
            && VWHook(objc_getClass("YTGuideFeedController"), @selector(handleEntries:), (IMP)hEntries, (IMP *)&oEntries);
        BOOL menu = VWHook(objc_getClass("YTGuideViewController_iPhone"), @selector(guideViewDidMaximize:),
            (IMP)hMaximize, (IMP *)&oMaximize);
        // 2.0.2 ma KUVideo, 1.2.0 ma KUAsset i KUShareManager
        VWHook(objc_getClass("KUVideo"), @selector(ytURL), (IMP)hVideoLink, (IMP *)&oVideoLink);
        VWHook(objc_getClass("KUAsset") ?: objc_getClass("KUAsset20130429"), @selector(ytURL),
            (IMP)hAssetLink, (IMP *)&oAssetLink);
        VWHook(object_getClass(objc_getClass("KUShareManager")), @selector(URLForAsset:), (IMP)hManagerLink,
            (IMP *)&oManagerLink);
        VWHook(objc_getClass("KUPrivacyTableViewSection"), @selector(uncheckAllRows), (IMP)hPrivacyRows,
            (IMP *)&oPrivacyRows);
        VWHook(objc_getClass("KUUploadSettingsTableSection"), @selector(uncheckAllRows), (IMP)hQualityRows,
            (IMP *)&oQualityRows);
        CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), NULL, VWForeground,
            (CFStringRef)UIApplicationWillEnterForegroundNotification, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        VWRemember();
        CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), NULL, VWRestore,
            (CFStringRef)UIApplicationDidFinishLaunchingNotification, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        NSLog(@"[VidWave] %@ %@: page %d, http %d, advice %d, sso %d, links %d, list %d, menu %d, window %d",
            [[NSBundle mainBundle] bundleIdentifier],
            [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"],
            page, all, advice, sso, links, list, menu, popoverOriginal != NULL);
    }
    [pool drain];
}
