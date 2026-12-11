#!/usr/bin/env bash
# Автотесты в настоящем Factorio (headless-сервер 2.1 с Space Age).
# Использование: FACTORIO=/путь/к/factorio [MODE=...] tools/run-tests.sh
#   FACTORIO — папка распакованного headless-сервера (в ней bin/x64/factorio и data/).
#   MODE:
#     fresh     (по умолчанию) — новая карта с модами;
#     saveload  — сервер сохраняет игру ровно на тике 2000 (game.server_save в тестовом моде),
#                 затем сохранение загружается и все оставшиеся проверки идут уже после загрузки;
#     migration — карта создаётся без модов Space Age+, затем моды добавляются
#                 (проверка on_configuration_changed — как у игрока с существующим сохранением);
#     player    — игра с настоящим игроком без экрана (--test-save): окна, кислород, лифт.
#   PRESET: casual | standard | hardcore — проверить набор настроек (по умолчанию «Свой»).
#   INFORMATRON — архив мода Informatron (зависимость ядра, дневник — его страница). Имя файла
#                 должно быть ровно informatron_<версия>.zip. По умолчанию — $FACTORIO/informatron_*.zip.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${FACTORIO:?Укажите FACTORIO=/путь/к/папке/factorio}"
MODE="${MODE:-fresh}"
INFORMATRON="${INFORMATRON:-$(ls "$FACTORIO"/informatron_*.zip 2>/dev/null | tail -1)}"
[ -f "${INFORMATRON:-}" ] || { echo "Нужен мод Informatron: положите informatron_<версия>.zip в $FACTORIO или задайте INFORMATRON=..."; exit 2; }
BIN="$FACTORIO/bin/x64/factorio"
LOG="$FACTORIO/factorio-current.log"
SAVE="$FACTORIO/sap-test.zip"

tools/package.sh >/dev/null
# PRESET=casual|standard|hardcore — собрать ядро с другим набором настроек по умолчанию.
if [ -n "${PRESET:-}" ]; then
  ptmp=$(mktemp -d)
  core=$(ls dist/space-age-plus-core_*.zip)
  (cd "$ptmp" && unzip -q "$OLDPWD/$core")
  sed -i "s/default_value = \"custom\"/default_value = \"$PRESET\"/" "$ptmp"/space-age-plus-core_*/settings.lua
  rm "$core"
  (cd "$ptmp" && zip -qr "$OLDPWD/$core" space-age-plus-core_*)
  rm -rf "$ptmp"
fi
mkdir -p "$FACTORIO/mods" "$FACTORIO/mods-off" "$FACTORIO/saves" # game.server_save пишет в saves/
rm -f "$FACTORIO/mods/mod-settings.dat" "$FACTORIO"/mods/space-age-plus-*.zip "$FACTORIO"/mods/sap-test_*.zip "$SAVE"
rm -f "$FACTORIO"/mods/informatron_*.zip
rm -f "$FACTORIO"/mods-off/*.zip "$FACTORIO"/saves/_autosave-sap-saveload.zip "$FACTORIO"/saves/sap-saveload.zip
tmp=$(mktemp -d); cp -r tests/sap-test "$tmp/sap-test_0.1.0"
# MODE=saveload: тестовый мод сам сохраняет игру на тике 2000 (см. saveload_mode в control.lua).
if [ "$MODE" = saveload ]; then echo "return true" > "$tmp/sap-test_0.1.0/saveload_mode.lua"; fi
(cd "$tmp" && zip -qr sap-test_0.1.0.zip sap-test_0.1.0)

install_mods() {
  cp dist/*.zip "$FACTORIO/mods/"
  cp "$tmp/sap-test_0.1.0.zip" "$FACTORIO/mods/"
  cp "$INFORMATRON" "$FACTORIO/mods/"
}

case "$MODE" in
  fresh)
    install_mods
    "$BIN" --create "$SAVE" >/dev/null
    ;;
  migration)
    # Карта без модов Space Age+ играет на сервере ~20 секунд, сохраняется при остановке,
    # затем моды добавляются — как у игрока, который ставит мод в идущую игру.
    "$BIN" --create "$SAVE" >/dev/null
    settings=$(mktemp)
    python3 -I - "$FACTORIO/data/server-settings.example.json" "$settings" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d.update({"name": "sap-test", "visibility": {"public": False, "lan": False},
          "require_user_verification": False, "auto_pause": False, "autosave_interval": 0})
json.dump(d, open(sys.argv[2], "w"))
PY
    timeout 20 "$BIN" --start-server "$SAVE" --server-settings "$settings" --port 34197 >/dev/null 2>&1 || true
    rm -f "$settings"
    grep -q "Saving progress: 100" "$LOG" || { echo "SAP-TEST FAIL migration: server did not save"; exit 1; }
    install_mods
    ;;
  saveload)
    # Настоящий сервер без паузы играет до тика 2000; там тестовый мод сам сохраняет карту
    # (saves/sap-saveload.zip), сервер останавливаем, и тесты продолжаются из этого сохранения.
    install_mods
    "$BIN" --create "$SAVE" >/dev/null
    settings=$(mktemp)
    python3 -I - "$FACTORIO/data/server-settings.example.json" "$settings" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d.update({"name": "sap-test", "visibility": {"public": False, "lan": False},
          "require_user_verification": False, "auto_pause": False, "autosave_interval": 0})
json.dump(d, open(sys.argv[2], "w"))
PY
    "$BIN" --start-server "$SAVE" --server-settings "$settings" --port 34197 >/dev/null 2>&1 &
    server=$!
    saved=""
    for _ in $(seq 180); do
      # Сохранение по команде мода на Linux идёт в фоне (non-blocking) и заканчивается
      # строкой «Saving finished»; блокирующее пишет «Saving progress: 100».
      if grep -q "SAP-TEST INFO server save requested" "$LOG" 2>/dev/null \
         && grep -q "Saving finished\|Saving progress: 100" "$LOG" 2>/dev/null \
         && [ -f "$FACTORIO/saves/sap-saveload.zip" ]; then saved=1; break; fi
      kill -0 "$server" 2>/dev/null || break
      sleep 1
    done
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
    rm -f "$settings"
    if [ -z "$saved" ] || [ ! -f "$FACTORIO/saves/sap-saveload.zip" ]; then
      echo "SAP-TEST FAIL saveload: server did not save at tick 2000"
      grep -n "SAP-TEST INFO\|[Ss]aving\|Quitting\|Error" "$LOG" | tail -30 || true
      ls -la "$FACTORIO/saves" || true
      exit 1
    fi
    cp "$FACTORIO/saves/sap-saveload.zip" "$SAVE"
    grep -h "SAP-TEST FAIL\|Error" "$LOG" | sed 's/^/before save: /' || true
    # Проверки до сохранения тоже считаются: их провал роняет весь прогон.
    failed_before_save=$(grep -c "SAP-TEST FAIL" "$LOG" || true)
    ;;
  player)
    # Игра с настоящим игроком (без экрана): окна, кислород, лифт.
    install_mods
    "$BIN" --create "$SAVE" >/dev/null
    rm -rf "$tmp"
    "$BIN" --test-save "$SAVE" --test-ticks 3000 --test-arg player >/dev/null 2>&1 || true
    grep -h "SAP-TEST\|Error" "$LOG"
    grep -q "SAP-TEST DONE failures=0" "$LOG"
    exit $?
    ;;
  *) echo "Unknown MODE=$MODE"; exit 2 ;;
esac
rm -rf "$tmp"

"$BIN" --benchmark "$SAVE" --benchmark-ticks 30000 --benchmark-runs 1 >/dev/null || true
grep -h "SAP-TEST\|Error" "$LOG"
grep -q "SAP-TEST DONE failures=0" "$LOG"
[ "${failed_before_save:-0}" -eq 0 ] || { echo "SAP-TEST FAIL saveload: ${failed_before_save} check(s) failed before the save"; exit 1; }
