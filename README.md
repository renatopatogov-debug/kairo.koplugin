# Kairo Manga (`kairo.koplugin`) para KOReader (Kindle)

Plugin de leitura de mangás para KOReader no Kindle, portando as fontes e a cascata de idiomas do **Kairo (`MangaProvider.kt`)**:
- **MangaDex** (`api.mangadex.org` + `uploads.mangadex.org`)
- **MangaLivre** (`https://mangalivre.blog`) e **MangaLer** (`https://mangaler.site`) via WordPress REST API + HTML parser
- **KakaManga** (`https://www.kakamanga.com` + CDN `img-r1.2xstorage.com`)

Requer KOReader 2024 ou mais recente (testado com releases recentes do repositório oficial).

## Instalação no Kindle
1. Conecte o Kindle no computador via USB.
2. Copie a pasta **`kairo.koplugin`** inteira para:
   ```text
   koreader/plugins/kairo.koplugin
   ```
3. Reinicie o KOReader.
4. Acesse no menu superior em **Ferramentas (ícone de chave) → Kairo Manga** (ou configure um gesto no Dispatcher para abrir direto).

## Recursos incluídos
- **Acorda o Wi-Fi do Kindle automaticamente** (`NetworkMgr`) antes de qualquer requisição online.
- **Cascata inteligente de capítulos**: ao abrir um mangá em `pt-br`, tenta `MangaDex (pt-br)` → `MangaLivre` → `MangaLer` → `MangaDex (en)` → `KakaManga (en)`.
- **Troca manual de fonte** dentro da tela do mangá.
- **Empacotamento nativo em `.cbz`** (LuaJIT puro, sem depender de binário `zip`), salvo em `koreader/kairo_downloads/` para não poluir sua biblioteca de livros.
- **Download em lote** (próximos 5 capítulos) e leitura offline com marcação `✓` e último capítulo lido `●`.
- **Biblioteca offline** (v1.1): lista tudo que já foi baixado, abre capítulos sem Wi-Fi, apaga capítulo (segure) ou apaga um mangá inteiro (segure na lista de mangás).
- **Busca paginada** (v1.1): lotes de 20 resultados com botão "Mais ››".

## Novidades da v1.1
- **Correção do gzip**: `ffi.loadlib` era chamado sem carregar o módulo `ffi/loadlib` do KOReader, então a descompressão gzip ficava sempre desativada (respostas maiores e mais lentas). Agora `ffi/zlib_h` + `ffi/loadlib` são carregados corretamente.
- **Downloads sem capítulo pela metade**: se alguma página falhar após a 1 tentativa automática de retry, o download é abortado e o temporário descartado — nenhum `.cbz` incompleto é mais salvo como "baixado".
- **Botões da tela inicial em linha única**: o `Button`/`TextWidget` do KOReader não suporta `\n` em texto (renderiza caracteres quebrados no e-ink); os botões agora usam rótulos simples e legíveis, com contadores de favoritos, histórico e biblioteca.
- **Biblioteca offline** no menu inicial: leitura e gestão dos `.cbz` baixados sem rede.
- **Paginação na busca**: navegou até o fim do lote? "Mais ››" busca o próximo lote de 20.

## Roadmap
- **Novos capítulos nos favoritos**: verificar periodicamente (ou via botão) se os mangás favoritados têm capítulos novos, com contador na tela inicial.
- **Cache de capítulos**: guardar a última lista de capítulos por mangá para abrir a lista offline (só o download das páginas continuaria precisando de rede).
- **Retomar download interrompido**: salvar as páginas já baixadas e continuar de onde parou em vez de descartar tudo.
