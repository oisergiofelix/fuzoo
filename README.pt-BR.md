<p align="center">
  <img src="docs/og.png" alt="fuzoo — o horário do outro, uma conta a menos" width="640">
</p>

<p align="center">
  <b>O horário do outro. Uma conta a menos.</b><br>
  <a href="https://oisergiofelix.github.io/fuzoo/">Site</a> ·
  <a href="https://oisergiofelix.github.io/fuzoo/roadmap.html">Roadmap</a> ·
  <a href="https://github.com/oisergiofelix/fuzoo/releases/latest/download/fuzoo.dmg">Baixar para macOS</a> ·
  <a href="README.md">English</a>
</p>

---

## Uma conta a menos no seu dia

Seu trabalho já pede decisões demais. Entender que horas são para um colega, um cliente ou outra equipe não precisa ser mais uma conta na sua cabeça.

O **fuzoo** deixa os horários de quem trabalha com você na barra de menus do Mac. Uma olhada resolve a conversão do horário atual, sem abrir outra aba ou interromper o que você estava fazendo.

```text
CG 16:16  SP 17:16
```

- **Antes de mandar uma mensagem:** veja o horário local do outro.
- **Ao conferir um convite ou uma remarcação:** tenha os horários atuais lado a lado como referência.
- **Ao trabalhar com várias equipes:** adicione fusos e use rótulos de cidades, pessoas ou equipes.

Ele começa com Campo Grande e São Paulo. Troque as cidades, adicione relógios e renomeie os rótulos pelo menu. Os relógios compartilham um único item da barra. Data local e início com o Mac são opcionais. A interface acompanha o idioma do sistema: português ou inglês.

## Por que existe

Trabalho remoto de Campo Grande, uma hora atrás de São Paulo. Todo convite, prazo e “falamos às 15h?” me fazia repetir a mesma conta. Quando a reunião mudava, eu precisava conferir tudo de novo.

Eu queria os horários à vista e um processo tão pequeno que pudesse esquecer que estava rodando. Daí nasceu o fuzoo: leve no Mac e uma conta a menos no dia.

## Local, aberto e feito para ficar pequeno

Os relógios funcionam sem internet e sem conta. Fusos e horário de verão seguem as regras do próprio macOS. O núcleo não precisa de Acessibilidade nem Gravação de Tela. O código é aberto sob licença MIT.

Monitor do Mac e limites de IA são extras opcionais, desligados por padrão e exibidos em itens separados. A integração de IA consulta os serviços dos provedores e pode pedir autorização do Chaves; veja os detalhes abaixo.

## O que vem a seguir

O foco é facilitar a combinação e a remarcação de horários: **consultar um horário futuro, copiar horários juntos e avisar quando a diferença entre fusos mudar**. Releases assinadas e notarizadas também são prioridade.

Esses recursos estão planejados e ainda não estão disponíveis. [Veja o roadmap público](https://oisergiofelix.github.io/fuzoo/roadmap.html) para as prioridades e o que já foi entregue.

## Quão pequeno

Memória, CPU e tamanho instalado abaixo são observações de desenvolvimento com os recursos opcionais desligados. O download corresponde à release pública v0.5.1; o build local de desenvolvimento e a release publicada diferem. Os recursos opcionais têm custo somente quando ligados.

| | fuzoo |
|---|---|
| Memória (`phys_footprint`) | **~8 MB observados** |
| CPU em repouso | **0,0% observado** com o monitor desligado |
| Download da release | **~195 KB** (`.dmg`, v0.5.1), Apple Silicon |
| App instalado (build local de desenvolvimento) | **~98 KB**, com helper e ícone |
| Dependências | **nenhuma** |
| Código | Objective-C / AppKit nativo, sem dependências de terceiros |

Os números de memória e CPU são observações no Mac de desenvolvimento, com a data ativada, o monitor opcional desligado e o fuzoo em repouso. Em uma comparação pequena, o mesmo relógio reescrito em C puro, chamando o runtime do Objective-C na mão, gastou levemente *mais*. A maior parte vem do AppKit e da conexão com o WindowServer; o código do fuzoo em si ocupa poucos KB.

### O que deixa ele tão pequeno

- **Acorda uma vez por minuto.** Um timer de relógio de parede dispara exatamente na virada do minuto e continua certo depois que o Mac dorme e acorda. A tolerância de 1 s deixa o macOS agrupar esse despertar com outros.
- **Sem formatadores de data.** A hora é aritmética pura sobre o offset UTC do fuso.
- **Fusos de verdade.** Identificadores IANA (`America/Campo_Grande`), então horário de verão e mudanças de regra vêm do próprio macOS.
- **Menu preguiçoso.** Ele só é montado quando você clica.
- **Monitor do Mac opcional.** Desligado, ele não tem item de barra, timer nem fonte de pressão de memória. Ligado, amostra o sistema inteiro a cada 30 segundos — nunca processos individuais. O texto conserva a cor nativa da barra; cor é somente um reforço semântico nas barrinhas ou no ponto de status.
- **Binário escovado.** Só Apple Silicon, sem a sobra da assinatura nem tabelas de símbolos sem uso, segmentos encaixados na página e textos da interface em UTF-8 e um ícone de 4 KB feito com a paleta da marca. O `make check` mostra a folga até cada limite de página.
- **Interface nativa.** AppKit, sem navegador embutido. O conector opcional de IA executa por pouco tempo em cada consulta e encerra.

## Instalar

1. [Baixe o `fuzoo.dmg`](https://github.com/oisergiofelix/fuzoo/releases/latest/download/fuzoo.dmg) e arraste o **fuzoo** para **Aplicativos**.
2. O fuzoo ainda não é notarizado pela Apple, então o macOS bloqueia a primeira abertura. Libere de um destes jeitos:
   - **Ajustes do Sistema → Privacidade e Segurança** → role até o fim → **Abrir Mesmo Assim**, ou
   - no Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/fuzoo.app
     ```
3. Clique no relógio → **Iniciar com o sistema**.
4. **Dica:** o relógio do próprio Mac já mostra a sua hora local. Para não vê-la duas vezes, deixe-o analógico: **Ajustes do Sistema → Central de Controle → Relógio → Opções do Relógio → Analógico**. Aí o fuzoo vira a única hora digital da barra.

O macOS controla a ordem dos itens da barra. Para colocar o fuzoo onde preferir, segure **⌘** e arraste; o macOS lembra a posição.

Prefere compilar? Só precisa do Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/oisergiofelix/fuzoo && cd fuzoo && make install
```

### Assinatura e atualizações

Builds locais são assinados ad hoc e podem precisar de uma nova confirmação do
Chaves quando o binário do conector muda. A release de produção usará um único
certificado **Developer ID Application**, com runtime endurecido, assinatura de
todos os executáveis internos e notarização da Apple. É essa identidade estável —
e não um truque de código — que permite ao Chaves reconhecer o conector entre
atualizações. `make production-check SIGN_IDENTITY="Developer ID Application: …"`
impede por engano uma distribuição ad hoc.

## Usar

Clique no relógio na barra de menus:

- **Cada relógio** → escolha uma cidade, **Outro fuso…** (qualquer fuso IANA), **Renomear rótulo…** ou **Remover**
- **Adicionar relógio**
- **Mostrar data** → Desligada ou Curta. O menu sempre mostra a data local completa.
- **Monitor do Mac** → mostra opcionalmente um item separado de saúde: `Mac ok · ▁▂▁▃▂▁`. Ele só amostra enquanto está visível; seu menu mostra CPU, memória aproximada e pressão de memória.
- **Conectar limites de IA…** → escolha Codex, Claude ou ambos. O item só aparece após a conexão; mostra o saldo atual, o reset e alertas discretos quando uma cota está baixa.
- **Iniciar com o sistema**
- **Roadmap público**

A interface segue o idioma do sistema (português ou inglês).

Prefere o terminal? Edite os relógios direto e reabra o app:

```bash
defaults write io.github.oisergiofelix.fuzoo clocks -array \
  '{label=CG;tz="America/Campo_Grande";}' '{label=SP;tz="America/Sao_Paulo";}'
```

## Limites de IA

Escolha **Conectar limites de IA…** e selecione Codex, Claude ou ambos. O fuzoo mostra,
em um item separado, com ícones locais dos apps e números, por exemplo `[Codex] 92 : [Claude] 81`: o **saldo restante da
sessão atual**. Se os ícones não estiverem disponíveis, aparecem os nomes. Clique para ver blocos informativos com a semana, o reset e a idade de cada leitura.

A conexão é explicada antes da primeira consulta. Ela usa somente o login já
existente do Codex e/ou a sessão do Claude, sem pedir que você copie tokens manualmente. **Conectar ou reparar Claude…** trata a autorização do Chaves quando ela
for necessária. Não precisa de Acessibilidade. Cada provedor é consultado no
máximo uma vez por minuto; uma falha ou pausa aumenta apenas as tentativas futuras.
Saldo indisponível, expirado ou antigo aparece como `—`. Os endpoints são internos
e podem mudar.

Para uma instalação nova: ative o item, selecione os provedores e confira o
primeiro saldo. Se Claude ficar indisponível, clique em **Conectar ou reparar
Claude…**, permita o acesso solicitado pelo Chaves e feche a confirmação. O app
verifica a leitura silenciosa antes de considerar a sessão utilizável.

## Desenvolver

```bash
make run       # compila e abre
make release   # build/fuzoo.dmg + build/fuzoo.zip
make brand     # regenera ícone e imagens a partir de tools/brand.m
make clean
```

Uma tag `v*` gera e publica a release pelo GitHub Actions.

Contribuições são bem-vindas. Uma regra: **o fuzoo não pode ficar mais pesado.** Se um recurso gasta memória ou acorda o processo com o menu fechado, provavelmente ele não pertence aqui.

## Licença

[MIT](LICENSE) © Sérgio Felix
