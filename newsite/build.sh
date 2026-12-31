#!/usr/bin/env bash
# ============================================================================
# Сборка объединённого сайта docs.blago.coop.
#
# Контент физически не переносится между репозиториями: скрипт раскладывает
# дерево build/ из двух источников и запускает mkdocs. Ровно этот же порядок
# повторяет CI — там mono уже клонируется рядом как mono-repo/.
#
#   MONO_DIR  — чекаут mono (по умолчанию ./mono-repo)
#   BUILD_DIR — куда собирать дерево (по умолчанию ./build)
#   OUT_DIR   — куда класть готовый сайт (по умолчанию ./site-preview)
# ============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NEWSITE="$ROOT/newsite"
MONO="${MONO_DIR:-$ROOT/mono-repo}"
BUILD="${BUILD_DIR:-$ROOT/build}"
OUT="${OUT_DIR:-$ROOT/site-preview}"
MONODOCS="$MONO/components/docs"

[ -d "$MONODOCS" ] || { echo "ОШИБКА: не найден чекаут mono: $MONODOCS" >&2; exit 1; }

echo "→ чищу $BUILD"
rm -rf "$BUILD"
mkdir -p "$BUILD/docs" "$BUILD/parts/blockchain/docs" "$BUILD/parts/platform/docs" "$BUILD/parts/apps/docs"

# ── корень: конфиг, главная, справочники, стили ────────────────────────────
cp "$NEWSITE/mkdocs.yml" "$BUILD/mkdocs.yml"
cp "$NEWSITE/docs/index.md" "$NEWSITE/docs/reference.md" "$BUILD/docs/"
mkdir -p "$BUILD/docs/css" "$BUILD/docs/js"
cp "$NEWSITE/docs/css/blago.css" "$NEWSITE/docs/css/apps-layer.css" "$BUILD/docs/css/"
# собственные ассеты нового сайта (логотипы) кладём ПОСЛЕ слияния чужих,
# чтобы одноимённые файлы старых сайтов их не перекрыли — см. ниже
[ -d "$NEWSITE/overrides" ] && cp -r "$NEWSITE/overrides" "$BUILD/overrides"
# хуки сборки: путь в mkdocs.yml считается от каталога сборки
cp -r "$NEWSITE/hooks" "$BUILD/hooks"

# макросы SDK/GraphQL живут в mono и работают на весь сайт
cp "$MONODOCS/main.py" "$BUILD/main.py"
# снимки GraphQL-схем приложений каталога для макроса app_operation
[ -d "$MONODOCS/app-schemas" ] && cp -r "$MONODOCS/app-schemas" "$BUILD/app-schemas"

# наследуем прежние стили и счётчик обоих сайтов
cp "$MONODOCS/docs/css/extra.css" "$BUILD/docs/css/extra.css" 2>/dev/null || true
cp "$MONODOCS/docs/js/metrika.js" "$BUILD/docs/js/metrika.js" 2>/dev/null || true

# ── ассеты: общая папка в корне сайта ──────────────────────────────────────
# И mono-доки, и доки экономики адресуют картинки абсолютно (/assets/...),
# поэтому ассеты обязаны лежать в корне — тогда переезд страницы по вкладкам
# ничего не ломает. Пересекающиеся имена в обоих репо побайтно идентичны.
mkdir -p "$BUILD/docs/assets"
cp -rn "$ROOT/docs/assets/." "$BUILD/docs/assets/" 2>/dev/null || true
cp -rn "$MONODOCS/docs/assets/." "$BUILD/docs/assets/" 2>/dev/null || true

# логотипы нового сайта — последними, поверх слитых ассетов
cp -r "$NEWSITE/docs/assets/." "$BUILD/docs/assets/"

# ── справочники: остаются в корне домена, макросы ссылаются на них абсолютно ─
for d in cdt standards sdk graphql contracts cooptypes api; do
  [ -d "$ROOT/docs/$d" ]     && cp -r "$ROOT/docs/$d"     "$BUILD/docs/" || true
  [ -d "$MONODOCS/docs/$d" ] && cp -r "$MONODOCS/docs/$d" "$BUILD/docs/" || true
done


# SDK-справочник и его typedoc.json — из mono. Макросы платформы читают
# docs/sdk/typedoc.json и без него печатают «не найден» вместо сигнатур.
# cp, а не rsync: в образе раннера Gitea rsync не установлен
if [ -d "$MONO/components/sdk/docs" ]; then
  rm -rf "$BUILD/docs/sdk"
  mkdir -p "$BUILD/docs/sdk"
  cp -r "$MONO/components/sdk/docs/." "$BUILD/docs/sdk/"
fi
# Схема GraphQL — из controller (её же копирует components/docs/sync-docs.sh).
if [ -d "$MONO/components/controller/docs" ]; then
  mkdir -p "$BUILD/docs/graphql"
  cp -r "$MONO/components/controller/docs/." "$BUILD/docs/graphql/"
fi

# ── слой «Блокчейн» ────────────────────────────────────────────────────────
B="$BUILD/parts/blockchain"
cp "$NEWSITE/parts/blockchain/mkdocs.yml" "$B/mkdocs.yml"
cp "$NEWSITE/parts/blockchain/index.md"   "$B/docs/index.md"
cp -r "$ROOT/docs/documentation/blockchain/." "$B/docs/"
cp -r "$ROOT/docs/documentation/cdt"    "$B/docs/"
cp -r "$ROOT/docs/documentation/fabric" "$B/docs/"
cp "$ROOT/docs/documentation/overview.md" "$B/docs/"
cp "$ROOT/docs/documentation/reactive-ship-reader.md" "$B/docs/"

python3 "$NEWSITE/fix-links.py" "$B/docs"

# ── слой «Платформа» ───────────────────────────────────────────────────────
P="$BUILD/parts/platform"
NEW="$MONODOCS/docs/new"
if [ -f "$MONODOCS/nav/platform.yml" ]; then
  cp "$MONODOCS/nav/platform.yml" "$P/mkdocs.yml"
  echo "  ⓘ меню «Платформа» взято из mono/components/docs/nav/platform.yml"
else
  cp "$NEWSITE/parts/platform/mkdocs.yml" "$P/mkdocs.yml"
fi
cp "$NEWSITE/parts/platform/index.md"   "$P/docs/index.md"
for d in accounts auth blockchain buh cashier chairman chatcoop connection contracts council \
         expenses factory installation meet navigator participant registration resources signature; do
  [ -d "$NEW/$d" ] && cp -r "$NEW/$d" "$P/docs/" || echo "  ⚠ нет раздела $d"
done

# ── слой «Приложения» ──────────────────────────────────────────────────────
A="$BUILD/parts/apps"
if [ -f "$MONODOCS/nav/apps.yml" ]; then
  cp "$MONODOCS/nav/apps.yml" "$A/mkdocs.yml"
  echo "  ⓘ меню «Приложения» взято из mono/components/docs/nav/apps.yml"
else
  cp "$NEWSITE/parts/apps/mkdocs.yml" "$A/mkdocs.yml"
fi
cp "$NEWSITE/parts/apps/index.md"   "$A/docs/index.md"
for d in marketplace blagorost edubridge ku robot dadata federation; do
  [ -d "$NEW/$d" ] && cp -r "$NEW/$d" "$A/docs/" || echo "  ⚠ нет приложения $d"
done

# Приложение, которого в этом чекауте mono ещё нет (документация едет с
# релизом позже конфига сайта), снимается с карточек обзора и из навигации:
# иначе карточка вела бы на 404, а mkdocs ругался бы на пункты без страниц.
python3 - "$A" <<'PYAPPS'
import os, re, sys
root = sys.argv[1]
nav_path, idx_path = os.path.join(root, 'mkdocs.yml'), os.path.join(root, 'docs', 'index.md')
nav, idx = open(nav_path, encoding='utf-8').read(), open(idx_path, encoding='utf-8').read()
for key in re.findall(r'<!-- app:([\w-]+) -->', idx):
    if os.path.isdir(os.path.join(root, 'docs', key)):
        continue
    idx = re.sub(r'<!-- app:' + key + r' -->.*?<!-- /app -->\n?', '', idx, flags=re.S)
    nav = re.sub(r'^  - [^\n]+:\n    - ' + key + r'/index\.md\n(?:    .*\n|\n)*?(?=^  - |\Z)', '', nav, flags=re.M)
    print(f"  ⓘ приложения {key} в mono нет — снято с обзора и из навигации")
# То же для отдельной страницы: меню сайта обновляется раньше, чем её текст
# доезжает с релизом mono, и пункт без файла вёл бы на 404.
kept = []
for line in nav.split('\n'):
    m = re.match(r'^\s+- (?:.+: )?(\S+\.md)\s*$', line)
    if m and not os.path.isfile(os.path.join(root, 'docs', m.group(1))):
        print(f"  ⓘ страницы {m.group(1)} в mono нет — пункт снят из навигации")
        continue
    kept.append(line)
nav = '\n'.join(kept)
open(nav_path, 'w', encoding='utf-8').write(nav)
open(idx_path, 'w', encoding='utf-8').write(idx)
PYAPPS


# ── защита от макросов ─────────────────────────────────────────────────────
# Плагин macros рендерит КАЖДУЮ страницу как шаблон Jinja. В доках экономики
# есть страницы с {{ }}, {% %} и якорями {#anchor} в заголовках — для них рендер надо
# выключить, иначе сборка падает на «unexpected char» в чужом синтаксисе.
python3 - "$BUILD/parts/blockchain/docs" <<'PYGUARD'
import os, sys, re
root = sys.argv[1]
patched = 0
for dirpath, _, files in os.walk(root):
    for f in files:
        if not f.endswith('.md'):
            continue
        path = os.path.join(dirpath, f)
        text = open(path, encoding='utf-8').read()
        if not any(t in text for t in ('{{', '{%', '{#')):
            continue
        if text.startswith('---\n'):
            end = text.index('\n---', 4)
            text = text[:end] + '\nrender_macros: false' + text[end:]
        else:
            text = '---\nrender_macros: false\n---\n\n' + text
        open(path, 'w', encoding='utf-8').write(text)
        patched += 1
print(f"  ⓘ рендер макросов выключен на {patched} страницах с Jinja в примерах")
PYGUARD

# ── сборка ─────────────────────────────────────────────────────────────────
echo "→ mkdocs build → $OUT"
cd "$BUILD"
mkdocs build --site-dir "$OUT" "$@"

# typedoc.json нужен только во время сборки — из него макросы берут сигнатуры
# и типы. В опубликованном сайте это мёртвые 200 МБ, которые вдобавок каждый
# деплой уезжают в git-историю ветки со статикой.
rm -f "$OUT/sdk/typedoc.json"

echo "✓ готово: $OUT ($(du -sh "$OUT" | cut -f1))"
