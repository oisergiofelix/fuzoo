#import "AIUsage.h"
#include <malloc/malloc.h>
#include <math.h>

BOOL fzPT;
void fzReadLanguage(void) { fzPT = [NSLocale.preferredLanguages.firstObject hasPrefix:@"pt"]; }
NSString *fzS(const char *utf8) {
    return (__bridge_transfer NSString *)CFStringCreateWithCStringNoCopy(NULL, utf8, kCFStringEncodingUTF8, kCFAllocatorNull);
}

static BOOL number(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()
        && isfinite([value doubleValue]);
}
// O helper já entrega reset_at em segundos desde 1970: sem formatter de datas aqui.
static NSDictionary *readWindow(id raw) {
    if (![raw isKindOfClass:NSDictionary.class] || ![raw[@"state"] isEqual:@"ok"]) return nil;
    id percent = raw[@"remaining_percent"], reset = raw[@"reset_at"];
    if (!number(percent) || [percent doubleValue] < 0 || [percent doubleValue] > 100) return nil;
    // A percentage with no reliable expiry must not live indefinitely.
    if (!number(reset) || [reset doubleValue] <= 0) return nil;
    return @{@"remaining": percent, @"reset": [NSDate dateWithTimeIntervalSince1970:[reset doubleValue]]};
}
NSDictionary *AIProviderSnapshot(id raw, NSDate *received) {
    if (![raw isKindOfClass:NSDictionary.class] || ![raw[@"state"] isEqual:@"ok"]) return nil;
    NSDictionary *session = readWindow(raw[@"session"]), *weekly = readWindow(raw[@"weekly"]);
    // A successful HTTP response is not enough: this feature promises the current
    // session. Never call a provider connected without that usable window.
    if (!session) return nil;
    return weekly ? @{@"received": received, @"session": session, @"weekly": weekly}
                  : @{@"received": received, @"session": session};
}
NSString *AIWindowRemaining(id window, NSDate *now) {
    if (![window isKindOfClass:NSDictionary.class] || [window[@"reset"] compare:now] != NSOrderedDescending) return @"—";
    return [NSString stringWithFormat:@"%.0f%%", [window[@"remaining"] doubleValue]];
}

static NSImage *templateIcon(NSString *path, CGFloat size) {
    NSImage *image = [[NSImage alloc] initWithContentsOfFile:[[path stringByDeletingPathExtension] stringByAppendingString:fzS("@2x.png")]]
                  ?: [[NSImage alloc] initWithContentsOfFile:path];
    image.template = YES;
    image.size = NSMakeSize(size, size);
    return image;
}

@interface AIIconCell : NSTextAttachmentCell
@end
@implementation AIIconCell
- (NSPoint)cellBaselineOffset {
    // Keep the visual centre fixed as the icon's optical size changes.
    return NSMakePoint(0, -4 - (self.image.size.height - 18) / 2);
}
@end


// Estado em ivars, não @property: sem 38 métodos de acesso, nomes e tipos no binário.
// (KVC ainda os encontra pelo nome com _, como no teste manual.)
@implementation AIUsage {
    NSStatusItem *_item;
    NSTask *_task;
    NSURL *_helperURL;
    NSDictionary *_codex, *_claude;
    NSString *_codexError, *_claudeError, *_lastTitle;
    NSTimeInterval _lastAttempt, _interval, _retryNotBefore;
    NSUInteger _failures;
    BOOL _stopped, _attempted, _codexEnabled, _claudeEnabled;
    id _terminationObserver;
    NSImage *_codexIcon, *_claudeIcon;
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _helperURL = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:fzS("Contents/Helpers/UsageBridge.app")];
    _interval = 60;
    NSUserDefaults *defs = NSUserDefaults.standardUserDefaults;
    _codexEnabled = [defs boolForKey:@"aiUsageCodexEnabled"];
    _claudeEnabled = [defs boolForKey:@"aiUsageClaudeEnabled"];
    // Só carrega o ícone do provedor que vai aparecer.
    if (_codexEnabled) _codexIcon = templateIcon(fzS("/Applications/ChatGPT.app/Contents/Resources/chatgptTemplate.png"), 18);
    if (_claudeEnabled) _claudeIcon = templateIcon(fzS("/Applications/Claude.app/Contents/Resources/TrayIconTemplate.png"), 22);
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.autosaveName = fzS("fuzoo.ai");
    _item.button.font = [NSFont monospacedDigitSystemFontOfSize:_item.button.font.pointSize weight:NSFontWeightRegular];
    _item.button.toolTip = L("Percentual restante da sessão atual. Consulta local, no máximo uma vez por minuto.", "Remaining in the current session. Local query, at most once a minute.");
    NSMenu *menu = [NSMenu new]; menu.autoenablesItems = NO; menu.delegate = (id)self; _item.menu = menu;
    // Sem observador de despertar: o timer de parede do relógio já dispara ao acordar
    // e chama refreshIfNeeded.
    [self updateTitle];
    return self;
}
- (BOOL)fresh:(NSDictionary *)snapshot at:(NSDate *)now {
    NSTimeInterval age = [now timeIntervalSinceDate:snapshot[@"received"] ?: NSDate.distantPast];
    return snapshot && age >= 0 && age < 180;
}
- (NSString *)balance:(NSDictionary *)snapshot at:(NSDate *)now {
    NSDictionary *session = snapshot[@"session"];
    if (![self fresh:snapshot at:now] || [session[@"reset"] compare:now] != NSOrderedDescending) return @"?";
    return [NSString stringWithFormat:@"%.0f", [session[@"remaining"] doubleValue]];
}
- (void)updateTitle {
    NSDate *now = NSDate.date;
    NSString *codex = _codexEnabled ? [self balance:_codex at:now] : nil;
    NSString *claude = _claudeEnabled ? [self balance:_claude at:now] : nil;
    // Chamado a cada minuto: só remonta o título quando um saldo mudou.
    NSString *key = [NSString stringWithFormat:fzS("%@|%@"), codex, claude];
    if ([key isEqualToString:_lastTitle]) return;
    _lastTitle = key;

    NSFont *font = _item.button.font;
    NSDictionary *normal = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.labelColor };
    NSMutableAttributedString *title = [NSMutableAttributedString new];
    // Sem arrays locais: eles ligariam a proteção de pilha (canário + 2 imports).
    for (int i = 0; i < 2; i++) {
        NSString *balance = i ? claude : codex;
        NSImage *icon = i ? _claudeIcon : _codexIcon;
        if (!balance) continue;
        if (title.length) [title appendAttributedString:[[NSAttributedString alloc] initWithString:@" : " attributes:normal]];
        // Color is deliberately an exception signal, never a second text color.
        NSColor *accent = nil;
        if ([balance isEqualToString:@"?"]) accent = NSColor.secondaryLabelColor;
        else if (balance.integerValue < 10) accent = NSColor.systemRedColor;
        else if (balance.integerValue < 30) accent = NSColor.systemOrangeColor;
        if (accent) [title appendAttributedString:[[NSAttributedString alloc] initWithString:@"● " attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: accent }]];
        if (icon) {
            NSTextAttachment *attachment = [NSTextAttachment new];
            attachment.attachmentCell = [[AIIconCell alloc] initImageCell:icon];
            [title appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
        } else [title appendAttributedString:[[NSAttributedString alloc] initWithString:i ? @"Claude" : @"Codex" attributes:normal]];
        [title appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:balance] attributes:normal]];
    }
    if (!title.length) [title appendAttributedString:[[NSAttributedString alloc] initWithString:L("IA não configurada", "AI not configured") attributes:normal]];
    _item.button.attributedTitle = title;
    _item.button.accessibilityLabel = [NSString stringWithFormat:fzS("Codex %@, Claude %@"),
        codex && ![codex isEqualToString:@"?"] ? codex : @"unavailable", claude && ![claude isEqualToString:@"?"] ? claude : @"unavailable"];
}
- (void)refreshIfNeeded {
    if (_stopped) return;
    [self updateTitle];
    NSTimeInterval uptime = NSProcessInfo.processInfo.systemUptime;
    if (!_codexEnabled && !_claudeEnabled) return;
    if (_task || uptime < _retryNotBefore || (_attempted && uptime - _lastAttempt < _interval)) return;
    _attempted = YES; _lastAttempt = uptime;
    NSTask *task = [NSTask new]; NSPipe *pipe = [NSPipe pipe];
    task.executableURL = [_helperURL URLByAppendingPathComponent:fzS("Contents/MacOS/usage-bridge")];
    // Só os provedores ligados: o helper não toca no que não foi escolhido.
    task.arguments = _codexEnabled && _claudeEnabled ? @[@"--background", @"--codex", @"--claude"]
                   : @[@"--background", _codexEnabled ? @"--codex" : @"--claude"];
    task.standardOutput = pipe; task.standardError = NSFileHandle.fileHandleWithNullDevice;
    _task = task;
    __weak AIUsage *weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
        id result = data.length <= 16384 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            AIUsage *owner = weakSelf;
            if (!owner || owner->_stopped || owner->_task != finished) return;
            owner->_task = nil;
            [owner acceptResult:finished.terminationStatus == 0 ? result : nil];
            // NSTask, pipe e JSON já foram liberados: devolve as páginas ao sistema.
            dispatch_async(dispatch_get_main_queue(), ^{ malloc_zone_pressure_relief(NULL, 0); });
        });
    };
    if (![task launchAndReturnError:NULL]) { _task = nil; [self acceptResult:nil]; }
}
- (NSString *)errorText:(id)raw {
    if (![raw isKindOfClass:NSDictionary.class]) return L("Consulta indisponível", "Usage unavailable");
    if ([raw[@"state"] isEqual:fzS("credentials_unavailable")])
        return L("Conecte a sessão ou autorize o acesso", "Sign in or authorize access");
    if ([raw[@"http_status"] isEqual:@401] || [raw[@"http_status"] isEqual:@403])
        return L("Sessão expirada ou acesso negado", "Session expired or access denied");
    if ([raw[@"http_status"] isEqual:@429]) return L("Serviço pediu uma pausa", "Service requested a pause");
    return L("Consulta indisponível", "Usage unavailable");
}
- (void)acceptResult:(id)raw {
    NSDictionary *result = [raw isKindOfClass:NSDictionary.class] ? raw : @{};
    NSDate *now = NSDate.date;
    // Replace on error too: never carry an old account's balance into a failed login.
    _codex = AIProviderSnapshot(result[@"codex"], now);
    _claude = AIProviderSnapshot(result[@"claude"], now);
    _codexError = _codex ? nil : [self errorText:result[@"codex"]];
    _claudeError = _claude ? nil : [self errorText:result[@"claude"]];
    _failures = (!_codex && !_claude) ? MIN(_failures + 1, 4) : 0;
    _interval = 60 * (1 << _failures);
    _retryNotBefore = 0;
    for (NSString *key in @[@"codex", @"claude"]) {
        id provider = result[key];
        if (![provider isKindOfClass:NSDictionary.class]) continue;
        BOOL paused = [provider[@"http_status"] isEqual:@429];
        if (paused) _interval = MAX(_interval, 900);
        id retry = provider[fzS("retry_after_seconds")];
        BOOL retryAfter = number(retry) && [retry doubleValue] > 0;
        if (retryAfter) _interval = MAX(_interval, MIN([retry doubleValue], 86400));
        if (paused || retryAfter) _retryNotBefore = NSProcessInfo.processInfo.systemUptime + _interval;
    }
    [self updateTitle];
}
// Informational rows are labels, not disabled commands. Native disabled
// menu text is too faint over a translucent menu background.
static NSTextField *label(NSString *title, NSFont *font, BOOL secondary, NSRect frame) {
    NSTextField *field = [NSTextField labelWithString:title];
    field.font = font;
    field.textColor = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    field.frame = frame;
    return field;
}
// Monta a linha direto como NSView, sem NSMenu/NSMenuItem temporários.
static NSView *row(NSString *title, BOOL heading, BOOL metadata) {
    NSRange reset = metadata ? NSMakeRange(NSNotFound, 0) : [title rangeOfString:@" - "];
    if (reset.location == NSNotFound) {
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 350, 25)];
        NSFont *font = metadata ? [NSFont systemFontOfSize:11]
                     : heading ? [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold] : [NSFont systemFontOfSize:13];
        [view addSubview:label(title, font, metadata, NSMakeRect(16, 4, 320, 18))];
        return view;
    }
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 350, 40)];
    [view addSubview:label([title substringFromIndex:NSMaxRange(reset)], [NSFont systemFontOfSize:11], YES, NSMakeRect(16, 2, 320, 16))];
    [view addSubview:label([title substringToIndex:reset.location], [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium], NO,
                           NSMakeRect(16, 19, 320, 18))];
    return view;
}
static void addBlock(NSMenu *menu, NSArray<NSView *> *rows) {
    CGFloat height = 12;
    for (NSView *view in rows) height += view.frame.size.height;
    NSView *block = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 350, height)];
    CGFloat top = height - 6;
    for (NSView *view in rows) {
        top -= view.frame.size.height;
        [view setFrameOrigin:NSMakePoint(0, top)];
        [block addSubview:view];
    }
    NSMenuItem *item = [NSMenuItem new]; item.view = block;
    [menu addItem:item];
}
- (void)provider:(NSString *)name snapshot:(NSDictionary *)snapshot error:(NSString *)error menu:(NSMenu *)menu {
    NSMutableArray<NSView *> *rows = [NSMutableArray arrayWithObject:row(name, YES, NO)];
    if (!snapshot) {
        [rows addObject:row(error ?: L("Aguardando consulta…", "Waiting for usage…"), NO, NO)];
        addBlock(menu, rows);
        return;
    }
    NSDate *now = NSDate.date;
    BOOL fresh = [self fresh:snapshot at:now];
    for (NSString *key in @[@"session", @"weekly"]) {
        NSDictionary *window = snapshot[key];
        if (!window) continue;
        NSString *label = [key isEqualToString:@"session"] ? L("Sessão", "Session") : L("Semana", "Week");
        NSString *value = fresh ? AIWindowRemaining(window, now) : @"—";
        NSInteger minutes = (NSInteger)ceil([window[@"reset"] timeIntervalSinceDate:now] / 60);
        NSString *remaining;
        if (minutes >= 1440) remaining = [NSString stringWithFormat:L("Reinicia em %ldd %ldh", "Resets in %ldd %ldh"), (long)minutes / 1440, (long)minutes / 60 % 24];
        else if (minutes >= 60) remaining = [NSString stringWithFormat:L("Reinicia em %ldh %02ldmin", "Resets in %ldh %02ldmin"), (long)minutes / 60, (long)minutes % 60];
        else if (minutes > 0) remaining = [NSString stringWithFormat:L("Reinicia em %ld min", "Resets in %ld min"), (long)minutes];
        else remaining = L("Janela encerrada; aguardando nova consulta", "Window ended; awaiting a new reading");
        [rows addObject:row([NSString stringWithFormat:fzS("%@: %@ - %@"), label, value, remaining], NO, NO)];
    }
    NSInteger age = MAX(0, (NSInteger)[now timeIntervalSinceDate:snapshot[@"received"]] / 60);
    [rows addObject:row(age == 0 ? L("Atualizado agora", "Updated just now")
                                 : [NSString stringWithFormat:L("Atualizado há %ld min%@", "Updated %ld min ago%@"), (long)age,
                                    fresh ? @"" : L(" - desatualizado", " - stale")], NO, YES)];
    addBlock(menu, rows);
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    addBlock(menu, @[row(L("Limites de IA - saldo restante", "AI limits - remaining allowance"), NO, YES)]);
    [menu addItem:NSMenuItem.separatorItem];
    if (_codexEnabled) [self provider:@"Codex" snapshot:_codex error:_codexError menu:menu];
    if (_codexEnabled && _claudeEnabled) [menu addItem:NSMenuItem.separatorItem];
    if (_claudeEnabled) [self provider:@"Claude" snapshot:_claude error:_claudeError menu:menu];
    [menu addItem:NSMenuItem.separatorItem];
    NSTimeInterval uptime = NSProcessInfo.processInfo.systemUptime;
    NSMenuItem *refresh = [menu addItemWithTitle:_task ? L("Atualizando…", "Refreshing…") : L("Atualizar agora", "Refresh now") action:@selector(refreshNow:) keyEquivalent:@""];
    refresh.target = self;
    refresh.enabled = !_task && uptime >= _retryNotBefore && (!_attempted || uptime - _lastAttempt >= 60);
    if (_claudeEnabled && !_claude)
        [menu addItemWithTitle:L("Reconectar Claude…", "Reconnect Claude…") action:@selector(connectClaude:) keyEquivalent:@""].target = self;
}
- (void)menuDidClose:(NSMenu *)menu {
    [menu removeAllItems];
    dispatch_async(dispatch_get_main_queue(), ^{ malloc_zone_pressure_relief(NULL, 0); });
}
- (void)refreshNow:(id)sender { _interval = 0; [self refreshIfNeeded]; }
- (void)connectClaude:(id)sender {
    // Observa o fim de apps só enquanto o conector está aberto: fora disso o fuzoo
    // não acorda quando qualquer outro app do Mac fecha.
    if (!_terminationObserver) {
        __weak AIUsage *weakSelf = self;
        _terminationObserver = [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidTerminateApplicationNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
                if (![app.bundleIdentifier isEqualToString:fzS("io.github.oisergiofelix.fuzoo.usage-bridge")]) return;
                AIUsage *owner = weakSelf;
                if (!owner) return;
                [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:owner->_terminationObserver];
                owner->_terminationObserver = nil;
                if (!owner->_stopped) { owner->_attempted = NO; [owner refreshIfNeeded]; }
            }];
    }
    NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
    config.activates = YES;
    __weak AIUsage *weakSelf = self;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:_helperURL configuration:config completionHandler:^(NSRunningApplication *app, NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{
            AIUsage *owner = weakSelf;
            if (owner) owner->_claudeError = L("Não foi possível abrir o conector", "Could not open the connector");
        });
    }];
}
- (void)stop {
    _stopped = YES;
    if (_task.running) [_task terminate];
    _task = nil;
    if (_terminationObserver) [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:_terminationObserver];
    _terminationObserver = nil;
    _item.menu.delegate = nil;
    if (_item) [NSStatusBar.systemStatusBar removeStatusItem:_item];
    _item = nil;
}
- (void)dealloc { [self stop]; }
@end
