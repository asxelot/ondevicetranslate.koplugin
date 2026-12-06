#!/bin/sh
# Regenerates ondevicetranslate.koplugin/l10n/ondevicetranslate.pot from the plugin sources
# and merges new strings into every .po file. Needs GNU gettext (xgettext, msgmerge).
set -eu
export LC_ALL=en_US.UTF-8
cd "$(dirname "$0")/../ondevicetranslate.koplugin"
xgettext --language=Lua --from-code=UTF-8 --keyword=_ --add-comments=TRANSLATORS \
    --package-name=ondevicetranslate.koplugin --package-version="$(sed -n 's/^local VERSION = "\(.*\)"/\1/p' main.lua)" \
    --msgid-bugs-address=https://github.com/asxelot/ondevicetranslate.koplugin/issues \
    --no-location -o l10n/ondevicetranslate.pot \
    _meta.lua main.lua ondevicetranslate_*.lua
# A header that stays the same between runs, so the template diffs cleanly.
{
    printf 'msgid ""\nmsgstr ""\n'
    printf '"Project-Id-Version: ondevicetranslate.koplugin\\n"\n'
    printf '"MIME-Version: 1.0\\n"\n'
    printf '"Content-Type: text/plain; charset=UTF-8\\n"\n'
    printf '"Content-Transfer-Encoding: 8bit\\n"\n\n'
    # drop xgettext's own header (everything up to the first blank line)
    sed '1,/^$/d' l10n/ondevicetranslate.pot
} > l10n/ondevicetranslate.pot.tmp
mv l10n/ondevicetranslate.pot.tmp l10n/ondevicetranslate.pot
for po in l10n/*.po; do
    [ -e "$po" ] || continue
    msgmerge --quiet --update --backup=none --no-fuzzy-matching --no-location "$po" l10n/ondevicetranslate.pot
    msgattrib --no-obsolete --output-file="$po" "$po"
done
echo "$(grep -c '^msgid "' l10n/ondevicetranslate.pot) entries (incl. header) in l10n/ondevicetranslate.pot"
