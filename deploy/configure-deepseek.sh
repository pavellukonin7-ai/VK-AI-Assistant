#!/usr/bin/env bash
set -Eeuo pipefail

env_file="/opt/vk-ai-bot/.env"
service="vk-ai-bot.service"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Запустите от root." >&2
  exit 1
fi
if [[ ! -f "${env_file}" ]]; then
  echo "Не найден ${env_file}." >&2
  exit 1
fi
if [[ ! -t 0 ]]; then
  echo "Нужен интерактивный терминал для безопасного ввода ключа." >&2
  exit 1
fi

read -r -s -p "API-ключ DeepSeek: " deepseek_key
echo
if [[ -z "${deepseek_key}" || "${deepseek_key}" == *$'\n'* ]]; then
  echo "Ключ пуст или содержит недопустимый перенос строки." >&2
  exit 1
fi
trap 'unset deepseek_key' EXIT

echo "Проверяю ключ через официальный DeepSeek API..."
if ! DEEPSEEK_KEY="${deepseek_key}" python3 - <<'PY'
import json
import os
from urllib.request import Request, urlopen

request = Request(
    "https://api.deepseek.com/chat/completions",
    data=json.dumps({
        "model": "deepseek-v4-pro",
        "messages": [{"role": "user", "content": "Ответь одним словом: готово"}],
        "thinking": {"type": "disabled"},
        "max_tokens": 32,
    }).encode(),
    headers={
        "Authorization": f"Bearer {os.environ['DEEPSEEK_KEY']}",
        "Content-Type": "application/json",
    },
    method="POST",
)
with urlopen(request, timeout=45) as response:
    data = json.load(response)
if not data.get("choices", [{}])[0].get("message", {}).get("content"):
    raise RuntimeError("DeepSeek не вернул текстовый ответ")
PY
then
  echo "Проверка ключа не прошла; конфигурация и сервис не изменены." >&2
  exit 1
fi
echo "Ключ и модель deepseek-v4-pro работают."

backup="/root/vk-ai-bot.env.before-deepseek.$(date -u +%Y%m%dT%H%M%SZ)"
cp -p -- "${env_file}" "${backup}"
chmod 0600 "${backup}"

DEEPSEEK_KEY="${deepseek_key}" python3 - "${env_file}" <<'PY'
import os
import sys
import tempfile
from pathlib import Path

path = Path(sys.argv[1])
stat = path.stat()
updates = {
    "OPENAI_API_KEY": os.environ["DEEPSEEK_KEY"],
    "OPENAI_BASE_URL": "https://api.deepseek.com",
    "OPENAI_MODEL": "deepseek-v4-pro",
}
lines = []
seen = set()
for line in path.read_text(encoding="utf-8").splitlines(keepends=True):
    key = line.split("=", 1)[0].strip()
    if key in updates:
        if key not in seen:
            lines.append(f"{key}={updates[key]}\n")
            seen.add(key)
    else:
        lines.append(line)
for key, value in updates.items():
    if key not in seen:
        if lines and not lines[-1].endswith("\n"):
            lines.append("\n")
        lines.append(f"{key}={value}\n")

fd, temp = tempfile.mkstemp(prefix=".env.tmp.", dir=path.parent)
try:
    os.fchmod(fd, stat.st_mode & 0o777)
    os.fchown(fd, stat.st_uid, stat.st_gid)
    with os.fdopen(fd, "w", encoding="utf-8") as output:
        output.writelines(lines)
    os.replace(temp, path)
except BaseException:
    if os.path.exists(temp):
        os.unlink(temp)
    raise
PY
unset deepseek_key

if ! systemctl restart "${service}" || ! systemctl is-active --quiet "${service}"; then
  cp -p -- "${backup}" "${env_file}"
  systemctl restart "${service}" || true
  echo "Сервис не запустился; восстановлены прежние настройки. Резервная копия: ${backup}" >&2
  exit 1
fi

echo "DeepSeek настроен. Сервис: $(systemctl is-active "${service}")"
echo "Резервная копия: ${backup}"
