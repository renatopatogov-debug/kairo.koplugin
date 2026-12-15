# Kairo Manga (`kairo.koplugin`) para KOReader (Kindle)

Plugin de leitura de mangás para KOReader no Kindle, portando as fontes e a cascata de idiomas do **Kairo (`MangaProvider.kt`)**:
- **MangaDex** (`api.mangadex.org` + `uploads.mangadex.org`)
- **MangaLivre** (`https://mangalivre.blog`) e **MangaLer** (`https://mangaler.site`) via WordPress REST API + HTML parser
- **KakaManga** (`https://www.kakamanga.com` + CDN `img-r1.2xstorage.com`)

## Instalação no Kindle
1. Conecte o Kindle no computador via USB.
2. Copie a pasta **`kairo.koplugin`** inteira para:
   ```text
   koreader/plugins/kairo.koplugin
   ```
3. Reinicie o KOReader.
4. Acesse no menu superior em **Ferramentas (ícone de chave) → Kairo Manga** (ou configure um gesto no Dispatcher para abrir direto).

## Recursos incluídos
- **Acorda o Wi-Fi do Kindle automaticamente** (`NetworkMgr:runWhenOnline`) antes de resolver DNS.
- **Cascata inteligente de capítulos**: ao abrir um mangá em `pt-br`, tenta `MangaDex (pt-br)` → `MangaLivre` → `MangaLer` → `MangaDex (en)` → `KakaManga (en)`.
- **Troca manual de fonte** dentro da tela do mangá.
- **Empacotamento nativo em `.cbz`** (LuaJIT puro, sem depender de binário `zip`), salvo em `koreader/kairo_downloads/` para não poluir sua biblioteca de livros.
- **Download em lote** (próximos 5 capítulos) e leitura offline com marcação `✓` e último capítulo lido `●`.
