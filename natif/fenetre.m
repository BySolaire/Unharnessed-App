// Ce que seule AppKit sait faire : les boutons de la fenetre, son deplacement, les menus du
// systeme, les fichiers deposes. Tout le reste de l'application est en Blood.
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <copyfile.h>
#import <util.h>
#import <sys/ioctl.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <libproc.h>
#import <objc/runtime.h>

static NSWindow *front(void) {
    if (NSApp.keyWindow) return NSApp.keyWindow;
    for (NSWindow *w in NSApp.windows) if (w.visible && w.frame.size.width > 300) return w;
    return nil;
}

// --------------------------------------------------------------------------- Fichiers deposes

static void nudge(void);
static NSMutableArray<NSString *> *dropped;
static NSDragOperation entered(id self, SEL op, id<NSDraggingInfo> info) {
    NSArray *urls = [info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    return urls.count ? NSDragOperationCopy : NSDragOperationNone;
}
static BOOL perform(id self, SEL op, id<NSDraggingInfo> info) {
    NSArray<NSURL *> *urls = [info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (!dropped) dropped = [NSMutableArray new];
    for (NSURL *u in urls) if (u.path) [dropped addObject:u.path];
    nudge();
    return urls.count > 0;
}
static BOOL prepare(id self, SEL op, id<NSDraggingInfo> info) { return YES; }

// Blood laisse le clic droit a AppKit : il lui revient ici sous la forme d'un clic avec Controle.
static void right(id self, SEL op, NSEvent *e) {
    for (int up = 0; up < 2; up++) {
        NSEvent *c = [NSEvent mouseEventWithType:up ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown location:e.locationInWindow modifierFlags:e.modifierFlags | NSEventModifierFlagControl
            timestamp:e.timestamp windowNumber:e.windowNumber context:nil eventNumber:e.eventNumber clickCount:1 pressure:up ? 0 : 1];
        [NSApp postEvent:c atStart:NO];
    }
}

static char kDressed;
// Appelee a chaque image : elle ne fait le travail qu'une fois par fenetre, sauf les boutons que
// macOS remet en place a chaque changement de taille.
void uh_dress(double x, double y) {
    if (!NSThread.isMainThread) return;
    for (NSWindow *w in NSApp.windows) {
        if (!w.visible || !(w.styleMask & NSWindowStyleMaskTitled) || w.frame.size.width < 300) continue;
        if (!objc_getAssociatedObject(w, &kDressed)) {
            objc_setAssociatedObject(w, &kDressed, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // L'application deplace elle-meme sa fenetre : un onglet doit pouvoir glisser.
            w.movable = NO;
            NSView *v = w.contentView;
            Class c = v.class;
            class_addMethod(c, @selector(draggingEntered:), (IMP)entered, "Q@:@");
            class_addMethod(c, @selector(draggingUpdated:), (IMP)entered, "Q@:@");
            class_addMethod(c, @selector(prepareForDragOperation:), (IMP)prepare, "B@:@");
            class_addMethod(c, @selector(performDragOperation:), (IMP)perform, "B@:@");
            [v registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
            class_addMethod([v.subviews.lastObject class], @selector(rightMouseDown:), (IMP)right, "v@:@");
        }
        if (w.styleMask & NSWindowStyleMaskFullScreen) continue;
        NSButton *b[3] = {[w standardWindowButton:NSWindowCloseButton], [w standardWindowButton:NSWindowMiniaturizeButton], [w standardWindowButton:NSWindowZoomButton]};
        if (!b[0] || !b[0].superview) continue;
        double tall = b[0].superview.frame.size.height;
        for (int i = 0; i < 3; i++) {
            NSPoint p = NSMakePoint(x + i * 23.0 - b[i].frame.size.width * 0.5, tall - y - b[i].frame.size.height * 0.5);
            if (!NSEqualPoints(b[i].frame.origin, p)) [b[i] setFrameOrigin:p];
        }
    }
}

static NSWindow *of_handle(uint64_t handle);
// Amene devant la fenetre que Blood connait sous ce numero.
void uh_raise(uint64_t handle) {
    NSWindow *w = of_handle(handle);
    if (w.miniaturized) [w deminiaturize:nil];
    [w makeKeyAndOrderFront:nil];
}

void uh_grab(int clicks) {
    NSWindow *w = front();
    if (!w) return;
    if (clicks >= 2) {
        NSString *what = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
        if ([what isEqual:@"Minimize"]) [w performMiniaturize:nil];
        else if (![what isEqual:@"None"]) [w performZoom:nil];
        return;
    }
    if (!(NSEvent.pressedMouseButtons & 1)) return;
    NSEvent *e = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:w.mouseLocationOutsideOfEventStream modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    [w performWindowDragWithEvent:e];
}

// Les chemins deposes depuis le dernier appel, separes par des octets nuls. Renvoie leur longueur.
size_t uh_drops(char *out, size_t cap) {
    if (!dropped.count) return 0;
    size_t n = 0;
    for (NSString *p in dropped) {
        const char *s = p.fileSystemRepresentation;
        size_t len = strlen(s) + 1;
        if (n + len > cap) break;
        memcpy(out + n, s, len);
        n += len;
    }
    [dropped removeAllObjects];
    return n;
}

// ------------------------------------------------------------------------------ Menu du systeme

@interface UHPopup : NSObject
@property(nonatomic) int result;
@property(nonatomic) BOOL open;
@end
@implementation UHPopup
- (void)pick:(NSMenuItem *)item { self.result = (int)item.tag; }
@end
static UHPopup *popup;
static NSMenu *building;
static NSMenuItem *parent;
enum { On = 1, Checked = 2, Rule = 4, Sub = 8 };

void uh_menu_begin(void) {
    building = [NSMenu new];
    building.autoenablesItems = NO;
    parent = nil;
    if (!popup) popup = [UHPopup new];
}
// Une ligne du menu ; avec `Sub`, elle va dans le sous-menu de la precedente.
void uh_menu_line(const char *label, const char *key, int mods, int flags, const char *icon, const char *font) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@(label) action:@selector(pick:) keyEquivalent:@(key)];
    item.keyEquivalentModifierMask = (mods & 1 ? NSEventModifierFlagCommand : 0) | (mods & 2 ? NSEventModifierFlagShift : 0)
        | (mods & 4 ? NSEventModifierFlagOption : 0) | (mods & 8 ? NSEventModifierFlagControl : 0);
    static int tag;
    if (!building.numberOfItems && !(flags & Sub)) tag = 0;
    item.tag = ++tag;
    item.target = popup;
    item.enabled = (flags & On) != 0;
    item.state = flags & Checked ? NSControlStateValueOn : NSControlStateValueOff;
    // L'icone vient de la meme police que le reste de l'interface.
    NSString *mark = @(icon);
    static NSFont *face;
    if (!face) {
        NSArray *all = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(font)]));
        if (all.count) face = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)all[0], 16, NULL));
    }
    if (mark.length && face) {
        NSImage *image = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
            CGContextRef c = NSGraphicsContext.currentContext.CGContext;
            UniChar u = [mark characterAtIndex:0];
            CGGlyph g;
            if (!CTFontGetGlyphsForCharacters((__bridge CTFontRef)face, &u, &g, 1)) return NO;
            CGPoint at = CGPointZero;
            CGContextSetGrayFillColor(c, 0, 1);
            CTFontDrawGlyphs((__bridge CTFontRef)face, &g, &at, 1, c);
            return YES;
        }];
        image.template = YES;
        item.image = image;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
        if (@available(macOS 27.0, *)) item.preferredImageVisibility = NSMenuItemImageVisibilityVisible;
#endif
    }
    NSMenu *into = building;
    if (flags & Sub && parent) {
        if (!parent.submenu) { parent.submenu = [NSMenu new]; parent.submenu.autoenablesItems = NO; }
        into = parent.submenu;
    } else parent = item;
    if (flags & Rule && into.numberOfItems) [into addItem:NSMenuItem.separatorItem];
    [into addItem:item];
}
// Ouvre le menu a la fin du tour de boucle : AppKit y garde la main tant qu'il est ouvert.
void uh_menu_open(double x, double y) {
    NSWindow *w = front();
    if (!w || popup.open) return;
    popup.result = 0;
    popup.open = YES;
    NSMenu *menu = building;
    building = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSView *v = w.contentView;
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(x, v.isFlipped ? y : v.bounds.size.height - y) inView:v];
        popup.open = NO;
        if (!popup.result) popup.result = -1;
        nudge();
    });
}
// 0 tant que le menu est ouvert, -1 s'il est ferme sans choix, sinon le rang de la ligne.
int uh_menu_choice(void) {
    if (!popup || popup.open) return 0;
    int r = popup.result;
    popup.result = 0;
    return r;
}

// ------------------------------------------------------------------------------------ Systeme

long long uh_zone(long long at) {
    time_t t = (time_t)at;
    struct tm m;
    return localtime_r(&t, &m) ? m.tm_gmtoff : 0;
}
// 1 : moins de mouvement ; 2 : moins de transparence.
int uh_wishes(void) {
    NSWorkspace *s = NSWorkspace.sharedWorkspace;
    return (s.accessibilityDisplayShouldReduceMotion ? 1 : 0) | (s.accessibilityDisplayShouldReduceTransparency ? 2 : 0);
}
// Rebondit dans le Dock quand l'application est derriere.
void uh_attention(void) { if (!NSApp.isActive) [NSApp requestUserAttention:NSInformationalRequest]; }
int uh_active(void) { return NSApp.isActive; }

// Une question du systeme. Renvoie 1 si le second bouton est choisi ; sans second bouton, un avis.
int uh_ask(const char *title, const char *text, const char *no, const char *yes) {
    NSAlert *a = [NSAlert new];
    a.messageText = @(title);
    a.informativeText = @(text);
    a.alertStyle = NSAlertStyleWarning;
    if (*yes) {
        // Le premier bouton repond a Entree : jamais celui qui efface.
        [a addButtonWithTitle:@(no)];
        [a addButtonWithTitle:@(yes)];
        return [a runModal] == NSAlertSecondButtonReturn;
    }
    [a addButtonWithTitle:@(no)];
    [a runModal];
    return 0;
}
// Droits, attributs et dates du premier fichier, pour le second.
int uh_dress_as(const char *from, const char *to) { return copyfile(from, to, NULL, COPYFILE_METADATA | COPYFILE_NOFOLLOW) == 0; }
void uh_reveal(const char *path) { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:@(path)]]; }

// Reveille la boucle de l'application apres un evenement qu'elle ne voit pas passer.
static void nudge(void) {
    NSEvent *e = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    [NSApp postEvent:e atStart:NO];
}

// ---------------------------------------------------------------------------------- Terminal

// Un shell dans un pseudo-terminal, ou `command` lancee par lui si elle n'est pas vide. `env` : des chaines
// « CLE=valeur » finies par zero, puis une vide. Entre fork et exec, seuls des appels surs. Renvoie le cote
// maitre, sans attente, ou -1.
int uh_pty(const char *dir, const char *command, const char *env, size_t length, int rows, int cols, int *pid) {
    (void)length;
    int count = 0;
    for (const char *p = env; *p; p += strlen(p) + 1) count++;
    char **list = calloc(count + 1, sizeof *list);
    int k = 0;
    for (const char *p = env; *p; p += strlen(p) + 1) list[k++] = (char *)p;
    char *args[] = {"-zsh", *command ? "-ilc" : "-il", *command ? (char *)command : NULL, NULL};
    struct winsize size = {rows, cols, 0, 0};
    int fd = -1;
    pid_t child = forkpty(&fd, NULL, NULL, &size);
    if (child == 0) {
        if (chdir(dir) != 0) _exit(126);
        execve("/bin/zsh", args, list);
        _exit(127);
    }
    free(list);
    if (child < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    *pid = child;
    return fd;
}
int uh_pty_size(int fd, int rows, int cols) { struct winsize size = {rows, cols, 0, 0}; return ioctl(fd, TIOCSWINSZ, &size); }
// Arrete tout ce qui vit dans le terminal ouvert par `pid` : un serveur a des enfants, et chacun peut garder
// son port. D'abord poliment, puis sans appel si `hard`. Renvoie combien de processus y vivaient encore.
int uh_pty_stop(int pid, int hard) {
    if (pid <= 1) return 0;
    int room = proc_listallpids(NULL, 0) + 64, left = 0;
    pid_t *all = calloc(room, sizeof *all);
    int count = proc_listallpids(all, room * (int)sizeof *all);
    for (int i = 0; i < count; i++) if (all[i] > 1 && getsid(all[i]) == pid) { kill(all[i], hard ? SIGKILL : SIGTERM); left++; }
    free(all);
    return left;
}

// ------------------------------------------------------------------------------------- Images

// CoreGraphics multiplie les couleurs par leur opacite ; Blood les attend entieres.
static void plain(uint8_t *p, size_t count) {
    for (; count--; p += 4) if (p[3] != 0 && p[3] != 255) for (int k = 0; k < 3; k++) { int v = (p[k] * 255 + p[3] / 2) / p[3]; p[k] = v > 255 ? 255 : v; }
}

// Une image de l'utilisateur, reduite a `side` pixels au plus et remise a l'endroit. RGBA simple.
int uh_picture(const char *path, int side, uint8_t *out, size_t cap, int *w, int *h) {
    NSURL *url = [NSURL fileURLWithPath:@(path)];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) return 0;
    NSDictionary *how = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @(side)};
    CGImageRef img = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)how);
    CFRelease(src);
    if (!img) return 0;
    size_t iw = CGImageGetWidth(img), ih = CGImageGetHeight(img);
    int done = 0;
    if (iw * ih * 4 <= cap && iw > 0 && ih > 0) {
        memset(out, 0, iw * ih * 4);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(out, iw, ih, 8, iw * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        if (c) {
            CGContextDrawImage(c, CGRectMake(0, 0, iw, ih), img);
            CGContextRelease(c);
            plain(out, iw * ih);
            *w = (int)iw; *h = (int)ih; done = 1;
        }
        CGColorSpaceRelease(space);
    }
    CGImageRelease(img);
    return done;
}

// Un logo, centre dans un carre de `side` pixels. AppKit lit aussi le SVG, et choisit dans une icone
// la taille qui convient. Refuse une image trop petite pour rester nette, ou demesuree. RGBA simple.
int uh_logo(const char *path, int side, uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSImage *image = [[NSImage alloc] initWithContentsOfFile:@(path)];
        NSSize s = image.size;
        if (!(s.width > 0 && s.height > 0) || cap < (size_t)side * side * 4) return 0;
        // Un dessin vectoriel n'a pas de pixels.
        NSInteger most = 0;
        BOOL vector = NO;
        for (NSImageRep *r in image.representations) { most = MAX(most, MAX(r.pixelsWide, r.pixelsHigh)); if (r.pixelsWide <= 0) vector = YES; }
        if ((!vector && most < 32) || most > 8192) return 0;
        memset(out, 0, (size_t)side * side * 4);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(out, side, side, 8, side * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        if (!c) return 0;
        double k = side / MAX(s.width, s.height), w = s.width * k, h = s.height * k;
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:NO];
        NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
        [image drawInRect:NSMakeRect((side - w) / 2, (side - h) / 2, w, h) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(c);
        plain(out, (size_t)side * side);
        return 1;
    }
}

// Ce que contient le presse-papiers en dehors du texte : des fichiers, ou une image que l'on range
// dans `dir`. Le texte l'emporte sur une image : les tableurs publient les deux.
size_t uh_paste(const char *dir, uint8_t *out, size_t cap) {
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    NSMutableData *all = [NSMutableData new];
    for (NSPasteboardItem *item in board.pasteboardItems) {
        NSString *raw = [item stringForType:NSPasteboardTypeFileURL];
        NSString *path = raw ? [NSURL URLWithString:raw].path : nil;
        BOOL folder = NO;
        if (path && [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&folder] && !folder) { [all appendData:[path dataUsingEncoding:NSUTF8StringEncoding]]; [all appendBytes:"" length:1]; }
    }
    if (all.length == 0 && [board stringForType:NSPasteboardTypeString].length == 0) {
        NSData *data = [board dataForType:NSPasteboardTypePNG];
        NSString *ext = @"png";
        if (!data) { data = [board dataForType:@"public.jpeg"]; if (data) ext = @"jpg"; }
        NSBitmapImageRep *rep = nil;
        if (!data) { NSData *tiff = [board dataForType:NSPasteboardTypeTIFF]; rep = tiff ? [[NSBitmapImageRep alloc] initWithData:tiff] : nil; data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; }
        // Les fournisseurs refusent les grandes images.
        if (data.length > 3670016 && [ext isEqual:@"png"]) {
            if (!rep) rep = [[NSBitmapImageRep alloc] initWithData:data];
            NSData *small = [rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{}];
            if (small && small.length < data.length) { data = small; ext = @"jpg"; }
        }
        if (data) {
            NSString *folder = [@(dir) stringByAppendingPathComponent:@"pasted"];
            [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0700} error:nil];
            NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"Image collée %lld.%@", (long long)(NSDate.date.timeIntervalSince1970 * 1000), ext]];
            if ([NSFileManager.defaultManager createFileAtPath:path contents:data attributes:@{NSFilePosixPermissions: @0600}]) { [all appendData:[path dataUsingEncoding:NSUTF8StringEncoding]]; [all appendBytes:"" length:1]; }
        }
    }
    if (all.length > cap) return 0;
    memcpy(out, all.bytes, all.length);
    return all.length;
}

// ------------------------------------------------------------------------------- Liquid Glass

// Sous la surface de Blood, transparente a cet endroit : le fond de la fenetre, puis le verre d'Apple
// de l'onglet actif. Rien ici ne recoit d'evenement. Repris de packaging/Glacier.m, sans la zone de
// redaction, que l'interface recouvre toujours.
@interface UHPlane : NSView
@property(nonatomic, strong) NSView *tab;
@end
@implementation UHPlane
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (NSView *)hitTest:(NSPoint)p { return nil; }
- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)isAccessibilityElement { return NO; }
@end
static char kPlane;
static NSWindow *of_handle(uint64_t handle) {
    SEL ask = NSSelectorFromString(@"shellHandle");
    for (NSWindow *w in NSApp.windows) {
        NSObject *d = (NSObject *)w.delegate;
        if (![d respondsToSelector:ask]) continue;
        uint64_t (*get)(id, SEL) = (uint64_t (*)(id, SEL))[d methodForSelector:ask];
        if (get(d, ask) == handle) return w;
    }
    return nil;
}
// Vrai si le verre est en place : l'interface laisse alors cet endroit transparent.
int uh_glass(uint64_t handle, const char *art, int on, int still, double x, double y, double w, double h) {
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (!NSThread.isMainThread) return 0;
    if (@available(macOS 26.0, *)) {
        NSWindow *win = of_handle(handle);
        if (!win) return 0;
        UHPlane *base = objc_getAssociatedObject(win, &kPlane);
        if (!on || w <= 0 || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency) { if (base && !base.hidden) base.hidden = YES; return 0; }
        if (!base) {
            NSView *root = win.contentView, *front = root.subviews.lastObject;
            if (![front.layer isKindOfClass:CAMetalLayer.class]) return 0;
            NSImage *paper = [[NSImage alloc] initWithContentsOfFile:@(art)];
            CGImageRef img = [paper CGImageForProposedRect:NULL context:nil hints:nil];
                if (!img) return 0;
            base = [[UHPlane alloc] initWithFrame:front.frame];
            base.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            base.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            base.wantsLayer = YES;
            base.layer.opaque = YES;
            base.layer.contents = (__bridge id)img;
            base.layer.contentsGravity = kCAGravityResize;
            NSGlassEffectView *g = [[NSGlassEffectView alloc] initWithFrame:NSMakeRect(0, 0, 120, 31)];
            g.style = NSGlassEffectViewStyleRegular;
            g.cornerRadius = 15.5;
            g.contentView = [[NSView alloc] initWithFrame:g.bounds];
            g.contentView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [base addSubview:g];
            base.tab = g;
            [root addSubview:base positioned:NSWindowBelow relativeTo:front];
            objc_setAssociatedObject(win, &kPlane, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (base.hidden) base.hidden = NO;
        NSRect r = NSMakeRect(x, y, w, h);
        if (!NSEqualRects(base.tab.frame, r)) base.tab.frame = r;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
        if (@available(macOS 27.0, *)) { NSGlassEffectView *g = (NSGlassEffectView *)base.tab; if (g.effectIsInteractive != !still) g.effectIsInteractive = !still; }
#endif
        [CATransaction commit];
        return 1;
    }
#endif
    return 0;
}

// Ouverte depuis le Finder, l'application n'a pas de terminal : ses derniers mots vont dans un fichier.
void uh_journal(const char *path, const char *version) {
    struct stat now, null, old;
    if (fstat(2, &now) || stat("/dev/null", &null) || now.st_rdev != null.st_rdev) return;
    int fresh = stat(path, &old) == 0 && old.st_size > 1000000 ? O_TRUNC : 0;
    int fd = open(path, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | fresh, 0600);
    if (fd < 0) return;
    dup2(fd, 2);
    close(fd);
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    dprintf(2, "--- %s · version %s\n", [f stringFromDate:NSDate.date].UTF8String, version);
}

// Ne jamais suivre un lien ni bloquer sur un tube. Si on a coupé une ligne, la sauter en entier.
size_t uh_tail(const char *path, uint64_t start, uint8_t *out, size_t cap) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return 0;
    struct stat st;
    ssize_t n = 0;
    if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && start < (uint64_t)st.st_size) {
        off_t at = MAX((off_t)start, st.st_size - (off_t)cap);
        n = pread(fd, out, st.st_size - at, at);
        if (n > 0 && at > (off_t)start) {
            uint8_t *first = memchr(out, '\n', n);
            n = first ? n - (first + 1 - out) : 0;
            if (n > 0) memmove(out, first + 1, n);
        }
    }
    close(fd);
    return n > 0 ? (size_t)n : 0;
}

// Un chemin cité par le modèle ne doit jamais lancer une app, un alias ou un script.
void uh_locate(const char *path, int folder) {
    NSURL *url = [NSURL fileURLWithPath:@(path)].URLByResolvingSymlinksInPath;
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    BOOL directory = NO;
    if (folder && [NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&directory] && directory &&
        ![ws isFilePackageAtPath:url.path]) {
        [ws selectFile:nil inFileViewerRootedAtPath:url.path];
    } else {
        [ws activateFileViewerSelectingURLs:@[url]];
    }
}

void uh_chime(void) {
    NSSound *sound = [NSSound soundNamed:@"Glass"];
    if (sound && !sound.isPlaying) [sound play];
}
