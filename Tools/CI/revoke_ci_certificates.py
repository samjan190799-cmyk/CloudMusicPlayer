#!/usr/bin/env python3
"""Отзывает сертификаты, созданные прошлыми запусками CI.

Каждый запуск сборки на одноразовой машине GitHub создаёт новые сертификаты подписи:
закрытые ключи старых пропадают вместе с машиной, поэтому переиспользовать их нельзя,
а Apple ограничивает число сертификатов в аккаунте. Скрипт отзывает только сертификаты
разработки и публикации, созданные через API («Created via API»), и пропускает созданные
за последние 30 минут (параллельный запуск). Сертификаты, созданные вручную, не трогает.
Уже загруженные в TestFlight сборки отзыв не затрагивает.
"""
import datetime
import json
import os
import sys
import time
import urllib.error
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com"
REVOCABLE_TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT", "DISTRIBUTION", "IOS_DISTRIBUTION"}
MARKER = "Created via API"


def make_token(key_id: str, issuer_id: str) -> str:
    path = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
    with open(path, "r", encoding="utf-8") as handle:
        private_key = handle.read()
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer_id, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


def request(token: str, method: str, path: str) -> dict:
    req = urllib.request.Request(API + path, method=method, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=30) as response:
        body = response.read()
        return json.loads(body) if body else {}


def created_at(expiration: str):
    """Сертификаты действуют год: дата создания ≈ срок действия минус 365 дней."""
    try:
        expires = datetime.datetime.fromisoformat(expiration.replace("Z", "+00:00"))
    except (ValueError, AttributeError):
        return None
    return expires - datetime.timedelta(days=365)


def main() -> int:
    key_id = os.environ.get("APPSTORE_KEY_ID", "")
    issuer_id = os.environ.get("APPSTORE_ISSUER_ID", "")
    if not key_id or not issuer_id:
        print("Нет ключа App Store Connect — пропускаем очистку сертификатов")
        return 0

    token = make_token(key_id, issuer_id)
    fields = "name,displayName,certificateType,expirationDate"
    data = request(token, "GET", f"/v1/certificates?limit=200&fields[certificates]={fields}")
    certificates = data.get("data", [])
    print(f"Сертификатов в аккаунте: {len(certificates)}")

    now = datetime.datetime.now(datetime.timezone.utc)
    revoked = 0
    for certificate in certificates:
        attributes = certificate.get("attributes", {})
        kind = attributes.get("certificateType") or ""
        names = " ".join(filter(None, [attributes.get("displayName"), attributes.get("name")]))
        expiration = attributes.get("expirationDate") or ""
        print(f"  • {kind} | {names} | действует до {expiration}")

        if kind not in REVOCABLE_TYPES or MARKER not in names:
            continue
        created = created_at(expiration)
        if created is not None and now - created < datetime.timedelta(minutes=30):
            print("    пропускаем: создан только что (возможно, параллельной сборкой)")
            continue
        try:
            request(token, "DELETE", f"/v1/certificates/{certificate['id']}")
            revoked += 1
            print("    отозван")
        except urllib.error.HTTPError as error:
            print(f"    не удалось отозвать: HTTP {error.code}")

    print(f"Отозвано старых сертификатов CI: {revoked}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
