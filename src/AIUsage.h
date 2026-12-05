#import <AppKit/AppKit.h>

// Textos da interface ficam como C strings UTF-8 (em __TEXT, metade do tamanho
// das NSString constantes com acento, que viram UTF-16 + 32 bytes de estrutura).
// fzS cria a NSString só no uso, sem copiar quando o texto é ASCII.
extern BOOL fzPT;  // interface em português se o sistema estiver em português
void fzReadLanguage(void);
NSString *fzS(const char *utf8);
#define L(ptString, enString) fzS(fzPT ? (ptString) : (enString))

// Sanitizes the helper's output. Missing or expired windows stay unavailable.
NSDictionary *AIProviderSnapshot(id raw, NSDate *received);
NSString *AIWindowRemaining(id window, NSDate *now);

@interface AIUsage : NSObject  // delegate de menu sem declarar o protocolo (menos metadados)
- (void)refreshIfNeeded;
- (void)menuNeedsUpdate:(NSMenu *)menu;
- (void)menuDidClose:(NSMenu *)menu;
- (void)stop;
@end
