// fuzoo — relógios de outros fusos horários na barra de menus do macOS.
// fuzoo — tiny world clocks for the macOS menu bar.
//
// Princípios / principles:
//   - interface nativa, sem dependências de terceiros;
//   - acorda uma vez por minuto, na virada exata, via timer de relógio de parede;
//   - hora calculada com aritmética (offset do fuso), sem DateFormatter;
//   - o menu só é montado quando alguém clica.

#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import "AIUsage.h"
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/vm_statistics.h>
#include <malloc/malloc.h>
#include <time.h>

#define SITE_URL fzS("https://oisergiofelix.github.io/fuzoo/")
#define ROADMAP_URL fzS("https://oisergiofelix.github.io/fuzoo/roadmap.html")


// {rótulo, nome PT, nome EN, identificador IANA}. Rótulo nil = título de seção.
static const char *const kPresets[][4] = {
    {nil, "Brasil", "Brazil", nil},
    {"SP", "São Paulo / Brasília", "São Paulo / Brasília", "America/Sao_Paulo"},
    {"CG", "Campo Grande", "Campo Grande", "America/Campo_Grande"},
    {"CB", "Cuiabá", "Cuiabá", "America/Cuiaba"},
    {"MAN", "Manaus", "Manaus", "America/Manaus"},
    {"RB", "Rio Branco", "Rio Branco", "America/Rio_Branco"},
    {"FN", "Fernando de Noronha", "Fernando de Noronha", "America/Noronha"},
    {nil, "Mundo", "World", nil},
    {"UTC", "UTC", "UTC", "UTC"},
    {"BA", "Buenos Aires", "Buenos Aires", "America/Argentina/Buenos_Aires"},
    {"NY", "Nova York", "New York", "America/New_York"},
    {"LA", "Los Angeles", "Los Angeles", "America/Los_Angeles"},
    {"LIS", "Lisboa", "Lisbon", "Europe/Lisbon"},
    {"LON", "Londres", "London", "Europe/London"},
    {"BER", "Berlim", "Berlin", "Europe/Berlin"},
    {"TYO", "Tóquio", "Tokyo", "Asia/Tokyo"},
};
#define NPRESETS (sizeof kPresets / sizeof kPresets[0])

static NSUserDefaults *defs;
static NSStatusItem *item;
static dispatch_source_t timer;
static NSStatusItem *monitorItem;
static dispatch_source_t monitorTimer;
static dispatch_source_t memoryPressureSource;
static AIUsage *aiUsage; // nil while disabled: no helper process or extra timer.
static NSArray<NSDictionary *> *clocks;  // só entradas válidas: {label, tz}
static NSArray<NSTimeZone *> *zones;     // alinhado com clocks
static NSCalendar *dateCalendar;
static NSInteger dateMode;                // 0 = desligada, 1 = curta
static host_cpu_load_info_data_t previousCpu;
static BOOL havePreviousCpu;
static BOOL haveCpuInterval;
static NSUInteger cpuPercent, highCpuSamples;
static uint64_t memoryUsed, memoryTotal;
static unsigned char cpuHistory[6];
static NSUInteger cpuHistoryNext;
static unsigned long memoryPressure = DISPATCH_MEMORYPRESSURE_NORMAL;
static mach_port_t hostPort;              // uma única referência ao host, reutilizada
static vm_size_t pageSize;
static NSString *lastClockTitle, *lastMonitorTitle;
static NSColor *lastMonitorAccent;

// Devolve ao sistema as páginas que o malloc guardou depois de menus/alertas.
// Assíncrono: roda depois que o autorelease pool do evento foi drenado.
static void trimNow(void *ctx) { (void)ctx; malloc_zone_pressure_relief(NULL, 0); }
static void trim(void) { dispatch_async_f(dispatch_get_main_queue(), NULL, trimNow); }

static const char *const kWeekdaysPT[] = {"Domingo", "Segunda", "Terça", "Quarta", "Quinta", "Sexta", "Sábado"};
static const char *const kMonthsPT[] = {"janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"};
static const char *const kMonthsShortPT[] = {"jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"};
static const char *const kWeekdaysEN[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
static const char *const kMonthsEN[] = {"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"};
static const char *const kMonthsShortEN[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};

static void refreshPresentation(void) {
    fzReadLanguage();
    if (!dateCalendar) dateCalendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    dateCalendar.timeZone = NSTimeZone.localTimeZone;
}

static NSString *dateText(NSDate *date, BOOL full) {
    NSDateComponents *c = [dateCalendar components:NSCalendarUnitWeekday | NSCalendarUnitDay | NSCalendarUnitMonth
                                          fromDate:date];
    NSUInteger weekday = MAX(1, c.weekday) - 1, month = MAX(1, c.month) - 1;
    if (fzPT)
        return [NSString stringWithFormat:full ? fzS("%@, %ld de %@") : fzS("%@, %ld %@"), fzS(kWeekdaysPT[weekday]), (long)c.day,
                fzS(full ? kMonthsPT[month] : kMonthsShortPT[month])];
    return [NSString stringWithFormat:fzS("%@, %@ %ld"), fzS(kWeekdaysEN[weekday]), fzS(full ? kMonthsEN[month] : kMonthsShortEN[month]), (long)c.day];
}

static NSString *memoryPressureText(void) {
    if (memoryPressure & DISPATCH_MEMORYPRESSURE_CRITICAL)
        return L("Memória crítica", "Memory critical");
    if (memoryPressure & DISPATCH_MEMORYPRESSURE_WARN)
        return L("Memória em aviso", "Memory warning");
    return @"Normal";
}

static NSString *memorySize(uint64_t bytes) {
    double gb = (double)bytes / (1024.0 * 1024.0 * 1024.0);
    return [NSString stringWithFormat:fzS("%.1f GB"), gb];
}

static NSString *cpuBars(void) {
    // ▁▂▃▄▆▇ como unichar: uma string montada de uma vez, sem 6 constantes NSString.
    // Buffer estático (só a thread principal usa): sem array na pilha, sem canário.
    static const unichar bars[] = {0x2581, 0x2582, 0x2583, 0x2584, 0x2586, 0x2587};
    static unichar out[6];
    for (NSUInteger i = 0; i < 6; i++) {
        unsigned char value = cpuHistory[(cpuHistoryNext + i) % 6];
        out[i] = bars[value < 10 ? 0 : value < 25 ? 1 : value < 45 ? 2 : value < 65 ? 3 : value < 85 ? 4 : 5];
    }
    return [NSString stringWithCharacters:out length:6];
}

static void updateMonitorTitle(void) {
    if (!monitorItem) return;
    NSColor *accent = nil;
    NSString *title, *bars = nil;
    BOOL pressure = memoryPressure & (DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL);
    if (pressure) {
        accent = memoryPressure & DISPATCH_MEMORYPRESSURE_CRITICAL ? NSColor.systemRedColor : NSColor.systemOrangeColor;
        title = [NSString stringWithFormat:@"● %@", memoryPressureText()];
    } else if (!haveCpuInterval) {
        title = L("Lendo…", "Reading…");
    } else {
        accent = highCpuSamples >= 2 ? NSColor.systemOrangeColor : NSColor.systemGreenColor;
        bars = cpuBars();
        title = [(highCpuSamples >= 2 ? L("CPU alta · ", "High CPU · ") : fzS("Mac ok · ")) stringByAppendingString:bars];
    }
    if (accent == lastMonitorAccent && [title isEqualToString:lastMonitorTitle]) return;
    lastMonitorTitle = title;
    lastMonitorAccent = accent;
    NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] initWithString:title
                                                                                 attributes:@{NSForegroundColorAttributeName : NSColor.labelColor}];
    if (pressure) [styled addAttribute:NSForegroundColorAttributeName value:accent range:NSMakeRange(0, 1)];
    else if (accent) [styled addAttribute:NSForegroundColorAttributeName value:accent
                                     range:NSMakeRange(title.length - bars.length, bars.length)];
    monitorItem.button.attributedTitle = styled;
}

static void sampleMonitor(void *ctx) {
    (void)ctx;
    @autoreleasepool {
        host_cpu_load_info_data_t current;
        mach_msg_type_number_t cpuCount = HOST_CPU_LOAD_INFO_COUNT;
        kern_return_t cpuResult = host_statistics(hostPort, HOST_CPU_LOAD_INFO,
                                                  (host_info_t)&current, &cpuCount);
        if (cpuResult == KERN_SUCCESS && havePreviousCpu) {
            natural_t busy = (current.cpu_ticks[CPU_STATE_USER] - previousCpu.cpu_ticks[CPU_STATE_USER]) +
                             (current.cpu_ticks[CPU_STATE_SYSTEM] - previousCpu.cpu_ticks[CPU_STATE_SYSTEM]) +
                             (current.cpu_ticks[CPU_STATE_NICE] - previousCpu.cpu_ticks[CPU_STATE_NICE]);
            natural_t total = busy + current.cpu_ticks[CPU_STATE_IDLE] - previousCpu.cpu_ticks[CPU_STATE_IDLE];
            if (total) cpuPercent = (NSUInteger)((100ULL * busy + total / 2) / total);
            if (!haveCpuInterval) {
                memset(cpuHistory, MIN(cpuPercent, 100), sizeof cpuHistory);
                haveCpuInterval = YES;
            } else {
                cpuHistory[cpuHistoryNext] = (unsigned char)MIN(cpuPercent, 100);
                cpuHistoryNext = (cpuHistoryNext + 1) % 6;
            }
            if (cpuPercent >= 85) highCpuSamples++; else highCpuSamples = 0;
        }
        if (cpuResult == KERN_SUCCESS) { previousCpu = current; havePreviousCpu = YES; }

        vm_statistics64_data_t vm;
        mach_msg_type_number_t vmCount = HOST_VM_INFO64_COUNT;
        if (host_statistics64(hostPort, HOST_VM_INFO64, (host_info64_t)&vm, &vmCount) == KERN_SUCCESS) {
            memoryUsed = ((uint64_t)vm.wire_count + vm.active_count + vm.inactive_count + vm.compressor_page_count) * pageSize;
            if (memoryTotal) memoryUsed = MIN(memoryUsed, memoryTotal);
        }
        updateMonitorTitle();
    }
}

static void stopMonitor(void) {
    if (monitorTimer) { dispatch_source_cancel(monitorTimer); monitorTimer = nil; }
    if (memoryPressureSource) { dispatch_source_cancel(memoryPressureSource); memoryPressureSource = nil; }
    havePreviousCpu = NO;
    haveCpuInterval = NO;
    highCpuSamples = 0;
    memoryUsed = 0;
    lastMonitorTitle = nil;
    memoryPressure = DISPATCH_MEMORYPRESSURE_NORMAL;
}

static void startMonitor(void) {
    if (monitorTimer) return;
    if (!hostPort) {
        hostPort = mach_host_self();
        host_page_size(hostPort, &pageSize);
        host_basic_info_data_t host;
        mach_msg_type_number_t hostCount = HOST_BASIC_INFO_COUNT;
        if (host_info(hostPort, HOST_BASIC_INFO, (host_info_t)&host, &hostCount) == KERN_SUCCESS)
            memoryTotal = host.max_mem;
    }
    memset(cpuHistory, 0, sizeof cpuHistory);
    cpuHistoryNext = 0;
    monitorTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler_f(monitorTimer, sampleMonitor);
    dispatch_source_set_timer(monitorTimer, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC),
                              30 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
    dispatch_activate(monitorTimer);

    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE, 0,
                                                        DISPATCH_MEMORYPRESSURE_NORMAL | DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
                                                        dispatch_get_main_queue());
    memoryPressureSource = source;
    dispatch_source_set_event_handler(source, ^{
        unsigned long state = dispatch_source_get_data(source);
        memoryPressure = state & DISPATCH_MEMORYPRESSURE_CRITICAL ? DISPATCH_MEMORYPRESSURE_CRITICAL :
                         state & DISPATCH_MEMORYPRESSURE_WARN ? DISPATCH_MEMORYPRESSURE_WARN : DISPATCH_MEMORYPRESSURE_NORMAL;
        updateMonitorTitle();
    });
    dispatch_activate(source);
    sampleMonitor(NULL);
}

static void load(void) {
    NSMutableArray *c = [NSMutableArray new], *z = [NSMutableArray new];
    for (id d in [defs arrayForKey:@"clocks"]) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        id l = d[@"label"], t = d[@"tz"];
        NSTimeZone *tz = [t isKindOfClass:NSString.class] ? [NSTimeZone timeZoneWithName:t] : nil;
        if (!tz) continue;
        [c addObject:@{@"label" : [l isKindOfClass:NSString.class] ? l : @"", @"tz" : t}];
        [z addObject:tz];
    }
    clocks = c;
    zones = z;
}

static void tick(void *ctx) {
    (void)ctx;
    @autoreleasepool {
        time_t now = time(NULL);
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:now];
        NSMutableString *s = [NSMutableString new];
        long localDay = 0;
        if (dateMode) {
            localDay = ((long)now + NSTimeZone.localTimeZone.secondsFromGMT) / 86400;
            [s appendString:dateText(date, NO)];
        }
        NSUInteger n = zones.count;
        for (NSUInteger i = 0; i < n; i++) {
            long z = (long)now + [zones[i] secondsFromGMTForDate:date];
            long t = z % 86400;
            if (t < 0) t += 86400;
            NSString *label = clocks[i][@"label"];
            if (s.length) [s appendString:dateMode ? @" · " : @"  "];
            if (label.length) [s appendFormat:@"%@ %02ld:%02ld", label, t / 3600, t / 60 % 60];
            else [s appendFormat:@"%02ld:%02ld", t / 3600, t / 60 % 60];
            if (dateMode) {
                long delta = z / 86400 - localDay;
                if (delta) [s appendFormat:@" %+ldd", delta];
            }
        }
        NSString *title = s.length ? s : @"fuzoo";
        // Só redesenha a barra quando o texto mudou.
        if (![title isEqualToString:lastClockTitle]) item.button.title = lastClockTitle = title;
        [aiUsage refreshIfNeeded];

        // Próximo disparo: exatamente na virada do minuto (relógio de parede,
        // então sobrevive a sono/despertar). 1 s de folga para o sistema agrupar.
        struct timespec next = {.tv_sec = now - now % 60 + 60};
        dispatch_source_set_timer(timer, dispatch_walltime(&next, 0), DISPATCH_TIME_FOREVER, NSEC_PER_SEC);
    }
}

static void save(NSArray *c) {
    [defs setObject:c forKey:@"clocks"];
    load();
    tick(NULL);
}

static NSString *offsetString(NSTimeZone *tz) {
    long o = [tz secondsFromGMTForDate:[NSDate date]];
    long a = labs(o);
    NSString *sign = o < 0 ? @"−" : @"+";
    if (a % 3600) return [NSString stringWithFormat:fzS("UTC%@%ld:%02ld"), sign, a / 3600, a / 60 % 60];
    return o ? [NSString stringWithFormat:fzS("UTC%@%ld"), sign, a / 3600] : @"UTC";
}

static NSString *cityName(NSString *tz) {
    return [tz.lastPathComponent stringByReplacingOccurrencesOfString:@"_" withString:@" "];
}

static void alert(NSString *title, NSString *text) {
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = text;
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
    trim();
}

// Pede rótulo (e fuso, se askTz). Retorna @[rótulo, fuso] ou nil se cancelado.
static NSArray<NSString *> *ask(NSString *title, NSString *label, NSString *tz, BOOL askTz) {
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    if (askTz)
        a.informativeText = L("Use um identificador IANA, como America/Sao_Paulo ou Europe/Lisbon.", "Use an IANA identifier, like America/New_York or Europe/Lisbon.");
    [a addButtonWithTitle:@"OK"];
    [a addButtonWithTitle:L("Cancelar", "Cancel")];

    NSTextField *fl = [NSTextField textFieldWithString:label ?: @""];
    NSTextField *fz = [NSTextField textFieldWithString:tz ?: @""];
    fl.placeholderString = L("Rótulo (ex.: CG)", "Label (e.g. NY)");
    fz.placeholderString = L("Fuso (ex.: America/Campo_Grande)", "Time zone (e.g. America/New_York)");
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, askTz ? 54 : 24)];
    fl.frame = NSMakeRect(0, askTz ? 30 : 0, 260, 24);
    fz.frame = NSMakeRect(0, 0, 260, 24);
    [v addSubview:fl];
    if (askTz) [v addSubview:fz];
    a.accessoryView = v;
    a.window.initialFirstResponder = fl;

    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse r = [a runModal];
    trim();
    if (r != NSAlertFirstButtonReturn) return nil;
    NSCharacterSet *ws = NSCharacterSet.whitespaceCharacterSet;
    return @[ [fl.stringValue stringByTrimmingCharactersInSet:ws], [fz.stringValue stringByTrimmingCharactersInSet:ws] ];
}

// Um objeto só para o AppKit chamar: delegate do app e dos menus, alvo das ações.
// Toda a lógica fica em funções C: método Objective-C custa nome, tipo, entrada na
// lista de métodos e seletor no binário; função estática não custa nada disso.
// Sem <NSApplicationDelegate, NSMenuDelegate>: a conformidade só embute metadados.
@interface Fuzoo : NSObject
@end

static Fuzoo *target;

// Ação de cada item: código + relógio (bits 8–15) + preset (bits 16–23), na tag.
enum { aPreset = 1, aOther, aRename, aRemove, aDateOff, aDateShort, aMonitor, aAI, aLogin, aAbout, aRoadmap };

static NSMenuItem *add(NSMenu *m, NSString *title, NSInteger tag) {
    NSMenuItem *it = [m addItemWithTitle:title action:@selector(act:) keyEquivalent:@""];
    it.target = target;
    it.tag = tag;
    return it;
}

static void info(NSMenu *m, NSString *title) {
    [m addItemWithTitle:title action:nil keyEquivalent:@""].enabled = NO;
}

static NSMenu *submenu(NSMenu *m, NSString *title) {
    NSMenu *sub = [NSMenu new];
    sub.autoenablesItems = NO;
    [m addItemWithTitle:title action:nil keyEquivalent:@""].submenu = sub;
    return sub;
}

static void setMonitorEnabled(BOOL enabled) {
    [defs setBool:enabled forKey:@"monitorEnabled"];
    if (!enabled) {
        stopMonitor();
        if (monitorItem) [NSStatusBar.systemStatusBar removeStatusItem:monitorItem];
        monitorItem = nil;
        return;
    }
    if (!monitorItem) {
        monitorItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
        monitorItem.autosaveName = fzS("fuzoo.monitor");
        NSMenu *m = [NSMenu new];
        m.delegate = (id)target;
        m.autoenablesItems = NO;
        monitorItem.menu = m;
    }
    startMonitor();
    updateMonitorTitle();
}

static void buildMonitorMenu(NSMenu *m) {
    if (!haveCpuInterval) {
        info(m, L("Lendo a primeira amostra…", "Taking the first sample…"));
    } else {
        info(m, [NSString stringWithFormat:L("CPU (últimos 30 s)  %lu%%", "CPU (last 30 s)  %lu%%"), (unsigned long)cpuPercent]);
        info(m, memoryTotal ? [NSString stringWithFormat:L("Memória (aprox.)  %@ de %@", "Memory (approx.)  %@ of %@"),
                                                         memorySize(memoryUsed), memorySize(memoryTotal)] : @"—");
        info(m, [NSString stringWithFormat:L("Pressão de memória  %@", "Memory pressure  %@"), memoryPressureText()]);
    }
    [m addItem:NSMenuItem.separatorItem];
    add(m, L("Ocultar monitor", "Hide monitor"), aMonitor);
}

static void addPresets(NSMenu *m, NSUInteger i, NSString *tz) {
    const char *current = tz.UTF8String;
    for (NSUInteger p = 0; p < NPRESETS; p++) {
        NSString *name = fzS(kPresets[p][fzPT ? 1 : 2]);
        if (!kPresets[p][0]) {
            if (p) [m addItem:NSMenuItem.separatorItem];
            info(m, name);
            continue;
        }
        NSMenuItem *it = add(m, [NSString stringWithFormat:fzS("%@  (%s)"), name, kPresets[p][0]], aPreset | i << 8 | p << 16);
        it.state = current && !strcmp(current, kPresets[p][3]);
    }
    [m addItem:NSMenuItem.separatorItem];
    add(m, L("Outro fuso…", "Other time zone…"), aOther | i << 8);
}

static void buildMenu(NSMenu *m) {
    info(m, dateText(NSDate.date, YES));
    [m addItem:NSMenuItem.separatorItem];

    NSUInteger n = clocks.count;
    for (NSUInteger i = 0; i < n; i++) {
        NSString *label = clocks[i][@"label"], *tz = clocks[i][@"tz"];
        NSMenu *sub = submenu(m, [NSString stringWithFormat:fzS("%@%@%@  (%@)"), label, label.length ? @" — " : @"",
                                                           cityName(tz), offsetString(zones[i])]);
        addPresets(sub, i, tz);
        add(sub, L("Renomear rótulo…", "Rename label…"), aRename | i << 8);
        [sub addItem:NSMenuItem.separatorItem];
        add(sub, L("Remover", "Remove"), aRemove | i << 8).enabled = n > 1;
    }

    [m addItem:NSMenuItem.separatorItem];
    addPresets(submenu(m, L("Adicionar relógio", "Add clock")), n, nil);

    [m addItem:NSMenuItem.separatorItem];
    NSMenu *dateSub = submenu(m, L("Mostrar data", "Show date"));
    add(dateSub, L("Desligada", "Off"), aDateOff).state = dateMode == 0;
    add(dateSub, L("Curta", "Short"), aDateShort).state = dateMode == 1;
    add(submenu(m, L("Monitor do Mac", "Mac monitor")), L("Mostrar monitor na barra", "Show monitor in menu bar"), aMonitor).state = monitorItem != nil;
    add(m, aiUsage ? L("Ocultar limites de IA", "Hide AI usage limits") : L("Conectar limites de IA…", "Connect AI usage limits…"), aAI);

    SMAppServiceStatus st = SMAppService.mainAppService.status;
    NSString *login = L("Iniciar com o sistema", "Open at login");
    if (st == SMAppServiceStatusRequiresApproval)
        login = [login stringByAppendingString:L(" (aprovar nos Ajustes…)", " (approve in Settings…)")];
    add(m, login, aLogin).state = st == SMAppServiceStatusEnabled;
    add(m, L("Sobre o fuzoo…", "About fuzoo…"), aAbout);
    add(m, L("Roadmap público", "Public roadmap"), aRoadmap);
    [m addItemWithTitle:L("Sair", "Quit") action:@selector(terminate:) keyEquivalent:@"q"];
}

static void setClock(NSUInteger i, NSString *label, NSString *tz) {
    NSMutableArray *c = [clocks mutableCopy];
    NSDictionary *d = @{@"label" : label, @"tz" : tz};
    if (i < c.count) c[i] = d;
    else [c addObject:d];
    save(c);
}

static void otherZone(NSUInteger i) {
    BOOL exists = i < clocks.count;
    NSArray *r = ask(exists ? L("Trocar fuso", "Change time zone") : L("Adicionar relógio", "Add clock"),
                     exists ? clocks[i][@"label"] : nil, exists ? clocks[i][@"tz"] : nil, YES);
    if (!r) return;
    if (![NSTimeZone timeZoneWithName:r[1]]) {
        alert(L("Fuso não encontrado", "Time zone not found"),
              [NSString stringWithFormat:L("“%@” não é um identificador IANA válido.", "“%@” is not a valid IANA identifier."), r[1]]);
        return;
    }
    setClock(i, r[0], r[1]);
}

static void toggleLogin(void) {
    SMAppService *s = SMAppService.mainAppService;
    if (s.status == SMAppServiceStatusRequiresApproval) {
        [SMAppService openSystemSettingsLoginItems];
        return;
    }
    NSError *e = nil;
    BOOL ok = s.status == SMAppServiceStatusEnabled ? [s unregisterAndReturnError:&e] : [s registerAndReturnError:&e];
    if (!ok) alert(L("Não foi possível alterar o início automático", "Couldn't change open at login"), e.localizedDescription);
}

static void toggleAIUsage(void) {
    if (aiUsage) { [aiUsage stop]; aiUsage = nil; }
    else {
        if (![defs boolForKey:@"aiUsageOnboarded"] ||
            (![defs boolForKey:@"aiUsageCodexEnabled"] && ![defs boolForKey:@"aiUsageClaudeEnabled"])) {
            NSAlert *a = [NSAlert new];
            a.messageText = L("Conectar limites de IA", "Connect AI usage limits");
            a.informativeText = L("O fuzoo consulta somente os limites da sua sessão já conectada, localmente e no máximo uma vez por minuto. Nenhum token é salvo, mostrado ou enviado a outro lugar. Escolha o que quer acompanhar.", "fuzoo reads only the limits from your already connected sessions, locally and at most once per minute. No token is saved, shown, or sent anywhere else. Choose what to track.");
            NSButton *codex = [NSButton checkboxWithTitle:@"Codex" target:nil action:nil];
            NSButton *claude = [NSButton checkboxWithTitle:@"Claude" target:nil action:nil];
            codex.frame = NSMakeRect(0, 26, 360, 24); codex.state = NSControlStateValueOn;
            claude.frame = NSMakeRect(0, 0, 360, 24); claude.state = NSControlStateValueOn;
            NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 360, 52)]; [v addSubview:codex]; [v addSubview:claude]; a.accessoryView = v;
            [a addButtonWithTitle:L("Conectar", "Connect")]; [a addButtonWithTitle:L("Agora não", "Not now")];
            NSModalResponse r = [a runModal];
            trim();
            BOOL useCodex = codex.state == NSControlStateValueOn, useClaude = claude.state == NSControlStateValueOn;
            if (r != NSAlertFirstButtonReturn || (!useCodex && !useClaude)) return;
            [defs setBool:useCodex forKey:@"aiUsageCodexEnabled"];
            [defs setBool:useClaude forKey:@"aiUsageClaudeEnabled"];
            [defs setBool:YES forKey:@"aiUsageOnboarded"];
        }
        aiUsage = [AIUsage new]; [aiUsage refreshIfNeeded];
    }
    [defs setBool:aiUsage != nil forKey:@"aiUsageEnabled"];
}

@implementation Fuzoo

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    target = self;
    defs = NSUserDefaults.standardUserDefaults;
    [defs registerDefaults:@{
        @"clocks" : @[
            @{@"label" : @"CG", @"tz" : @"America/Campo_Grande"},
            @{@"label" : @"SP", @"tz" : @"America/Sao_Paulo"},
        ],
    }];
    dateMode = [defs integerForKey:@"dateMode"];
    refreshPresentation();
    load();

    // O macOS controla a ordem dos itens da barra. autosaveName faz com que ele
    // preserve a posição que a pessoa escolher com ⌘ + arrastar.
    item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    item.autosaveName = @"fuzoo";
    item.button.font = [NSFont monospacedDigitSystemFontOfSize:item.button.font.pointSize weight:NSFontWeightRegular];
    NSMenu *m = [NSMenu new];
    m.delegate = (id)self;
    m.autoenablesItems = NO;
    item.menu = m;

    if ([defs boolForKey:@"monitorEnabled"]) setMonitorEnabled(YES);
    if ([defs boolForKey:@"aiUsageEnabled"] && [defs boolForKey:@"aiUsageOnboarded"] &&
        ([defs boolForKey:@"aiUsageCodexEnabled"] || [defs boolForKey:@"aiUsageClaudeEnabled"])) aiUsage = [AIUsage new];

    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler_f(timer, tick);
    dispatch_activate(timer);
    tick(NULL);

    // Relógio, fuso ou idioma do sistema mudou: redesenha e realinha o timer.
    // As notificações também chegam em act: (por seletor, sem blocos).
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(act:) name:NSSystemClockDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(act:) name:NSSystemTimeZoneDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(act:) name:NSCurrentLocaleDidChangeNotification object:nil];
}

// Menus montados sob demanda: os itens só existem enquanto o menu está aberto.
- (void)menuNeedsUpdate:(NSMenu *)m {
    [m removeAllItems];
    if (m == monitorItem.menu) buildMonitorMenu(m);
    else buildMenu(m);
}

- (void)menuDidClose:(NSMenu *)m {
    [m removeAllItems];
    trim();
}

// Única ação: itens de menu (pela tag) e notificações do sistema.
- (void)act:(id)sender {
    if (![sender isKindOfClass:NSMenuItem.class]) {
        refreshPresentation();
        lastClockTitle = nil;
        tick(NULL);
        return;
    }
    NSInteger tag = [sender tag];
    NSUInteger i = tag >> 8 & 255, p = tag >> 16;
    switch (tag & 255) {
    case aPreset: setClock(i, fzS(kPresets[p][0]), fzS(kPresets[p][3])); break;
    case aOther: otherZone(i); break;
    case aRename: {
        NSArray *r = ask(L("Renomear rótulo", "Rename label"), clocks[i][@"label"], nil, NO);
        if (r) setClock(i, r[0], clocks[i][@"tz"]);
        break;
    }
    case aRemove: {
        NSMutableArray *c = [clocks mutableCopy];
        [c removeObjectAtIndex:i];
        save(c);
        break;
    }
    case aDateOff: case aDateShort:
        dateMode = (tag & 255) == aDateShort;
        [defs setInteger:dateMode forKey:@"dateMode"];
        tick(NULL);
        break;
    case aMonitor: setMonitorEnabled(!monitorItem); break;
    case aAI: toggleAIUsage(); break;
    case aLogin: toggleLogin(); break;
    case aAbout: case aRoadmap:
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:(tag & 255) == aAbout ? SITE_URL : ROADMAP_URL]];
        break;
    }
}

@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        Fuzoo *delegate = [Fuzoo new];  // NSApp.delegate é weak; esta referência vive até o fim
        app.delegate = (id)delegate;
        [app run];
    }
    return 0;
}
