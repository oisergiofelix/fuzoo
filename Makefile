APP     := fuzoo
BUNDLE  := build/$(APP).app
BIN     := $(BUNDLE)/Contents/MacOS/$(APP)
# Só Apple Silicon: sem a cópia x86_64, cada binário tem metade do tamanho.
ARCHS   ?= -arch arm64
# -fno-objc-exceptions: sem @try no código; tira personality/unwind (exceção no Cocoa é fatal).
CFLAGS  := -Oz -flto -fobjc-arc -fno-objc-exceptions -mmacosx-version-min=13.0 -Wall -Wextra -Wno-unused-parameter
# -no_function_starts: tira a tabela de início de funções (só serve a profilers/crash logs).
# -objc_stubs_small: stubs de objc_msgSend de 12 bytes em vez de 32.
# -no_data_const: __DATA_CONST e __DATA num segmento só (uma página a menos).
# -no_exported_symbols: um executável não exporta nada; o dyld entra pelo LC_MAIN.
SHRINK  := -Wl,-dead_strip -Wl,-no_function_starts -Wl,-objc_stubs_small -Wl,-no_data_const -Wl,-no_exported_symbols
# No app (arm64): C strings e nomes de seletores vão para a página de dados,
# que tinha ~8 KB livres. Assim __TEXT cabe em 32 KB em vez de 48 KB. São lidos
# por ponteiro, então o lugar não importa ao runtime; a página de dados já é suja.
TEXT_TO_DATA := -Xarch_arm64 -Wl,-rename_section,__TEXT,__cstring,__DATA,__cstring \
                -Xarch_arm64 -Wl,-rename_section,__TEXT,__objc_methname,__DATA,__objc_methname
LDFLAGS := -framework AppKit -framework ServiceManagement $(SHRINK) $(TEXT_TO_DATA)
SIGN_IDENTITY ?= -
# Hash por página de 16 KB (a do arm64) em vez de 4 KB: quatro vezes menos hashes.
CS_PAGES := --pagesize 16384

# Depois de assinar, na assinatura ad-hoc: tira os ~18 KB de zeros que o codesign
# reserva para um CMS que não existe (tools/sigtrim.py). Com Developer ID nada
# muda: o CMS assina os hashes e eles não podem mudar.
ifeq ($(SIGN_IDENTITY),-)
define shrink_signed
	python3 -I tools/sigtrim.py $(1)
endef
else
define shrink_signed
endef
endif

.PHONY: app run zip dmg release install brand check clean

app: $(BIN)

$(BIN): src/main.m src/AIUsage.m src/AIUsage.h tools/sigtrim.py tools/symtrim.py Info.plist assets/$(APP).icns build/usage-bridge tools/UsageBridge-Info.plist
	@mkdir -p $(dir $@) $(BUNDLE)/Contents/Resources
	clang $(CFLAGS) $(ARCHS) src/main.m src/AIUsage.m $(LDFLAGS) -o $@
	strip $@
	python3 -I tools/symtrim.py $@
	plutil -convert binary1 -o $(BUNDLE)/Contents/Info.plist Info.plist
	cp assets/$(APP).icns $(BUNDLE)/Contents/Resources/
	@mkdir -p $(BUNDLE)/Contents/Helpers/UsageBridge.app/Contents/MacOS
	cp build/usage-bridge $(BUNDLE)/Contents/Helpers/UsageBridge.app/Contents/MacOS/
	plutil -convert binary1 -o $(BUNDLE)/Contents/Helpers/UsageBridge.app/Contents/Info.plist tools/UsageBridge-Info.plist
	codesign --force --options runtime --timestamp $(CS_PAGES) --sign "$(SIGN_IDENTITY)" $(BUNDLE)/Contents/Helpers/UsageBridge.app
	$(call shrink_signed,$(BUNDLE)/Contents/Helpers/UsageBridge.app/Contents/MacOS/usage-bridge)
	codesign --force --options runtime --timestamp $(CS_PAGES) --sign "$(SIGN_IDENTITY)" $(BUNDLE)
	$(call shrink_signed,$(BIN))

run: app
	open $(BUNDLE)

zip: app
	cd build && rm -f $(APP).zip && ditto -c -k --keepParent $(APP).app $(APP).zip

dmg: app
	rm -rf build/dmg build/$(APP).dmg
	mkdir -p build/dmg && cp -R $(BUNDLE) build/dmg/ && ln -s /Applications build/dmg/Applications
	hdiutil create -quiet -volname $(APP) -srcfolder build/dmg -fs HFS+ -ov -format ULMO build/$(APP).dmg
	rm -rf build/dmg

release: zip dmg

# Distribution must use one stable Developer ID identity. Ad-hoc builds are only
# for local development and may legitimately trigger a Keychain prompt again.
.PHONY: production-check
production-check: check
	@test "$(SIGN_IDENTITY)" != "-" || (echo "Set SIGN_IDENTITY to a Developer ID Application certificate." >&2; exit 2)
	codesign --verify --deep --strict --verbose=2 $(BUNDLE)

check: app usage-check
	plutil -lint $(BUNDLE)/Contents/Info.plist
	codesign --verify --deep --strict $(BUNDLE)
	lipo $(BIN) -verify_arch arm64
	lipo $(BUNDLE)/Contents/Helpers/UsageBridge.app/Contents/MacOS/usage-bridge -verify_arch arm64
	@python3 -I tools/headroom.py $(BIN) $(BUNDLE)/Contents/Helpers/UsageBridge.app/Contents/MacOS/usage-bridge

install: app
	rm -rf /Applications/$(APP).app
	cp -R $(BUNDLE) /Applications/

# Regenera ícone e imagens do site a partir de tools/brand.m (não roda no build normal).
brand:
	@mkdir -p build/brand
	clang -fobjc-arc -framework AppKit tools/brand.m -o build/brand/brand
	build/brand/brand build/brand
	# .icns com paleta da marca e só 5 imagens (~4 KB); sem o iconutil, que recomprimiria.
	python3 -I tools/icns-snap.py build/brand/$(APP).iconset assets/$(APP).icns
	python3 -I tools/png-shrink.py build/brand/og.png build/brand/icon.png
	cp build/brand/og.png build/brand/icon.png docs/

clean:
	rm -rf build

# One-shot usage helper. No launch agent, daemon or resident process.
# Sem AppKit: o helper o carrega com dlopen só no modo de autorização (com janela).
HELPER_LIBS := -framework Foundation -framework Security -lsqlite3
build/usage-bridge: tools/usage-bridge.m tools/symtrim.py Makefile
	@mkdir -p build
	clang $(CFLAGS) $(ARCHS) $< $(HELPER_LIBS) $(SHRINK) -o $@
	strip $@
	python3 -I tools/symtrim.py $@

# Same helper with manual diagnostics (--self-test, --diagnostic, --provider…).
# Never shipped inside fuzoo.app.
build/usage-bridge-diag: tools/usage-bridge.m Makefile
	@mkdir -p build
	clang $(CFLAGS) -DFUZOO_DIAG $< $(HELPER_LIBS) -o $@

.PHONY: usage-check
usage-check: build/usage-bridge build/usage-bridge-diag
	build/usage-bridge-diag --self-test
	clang $(CFLAGS) -I src tests/AIUsageTests.m src/AIUsage.m -framework AppKit -o build/ai-usage-tests
	build/ai-usage-tests

.PHONY: usage-authorizer
usage-authorizer: build/usage-bridge-diag tools/UsageBridge-Info.plist
	@mkdir -p "build/Fuzoo Usage Bridge.app/Contents/MacOS"
	cp build/usage-bridge-diag "build/Fuzoo Usage Bridge.app/Contents/MacOS/usage-bridge"
	cp tools/UsageBridge-Info.plist "build/Fuzoo Usage Bridge.app/Contents/Info.plist"
	codesign --force --sign - "build/Fuzoo Usage Bridge.app"
