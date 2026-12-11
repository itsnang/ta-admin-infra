import html
import json
import os
import urllib.request

import boto3

ssm = boto3.client("ssm")
_CACHE: dict[str, str] = {}


def _get_telegram_config() -> tuple[str, str]:
    if "token" in _CACHE and "chat_id" in _CACHE:
        return _CACHE["token"], _CACHE["chat_id"]

    env = os.environ["ENV"]
    token_param = f"/ta-admin-infra/{env}/TELEGRAM_BOT_TOKEN"
    chat_param = f"/ta-admin-infra/{env}/TELEGRAM_CHAT_ID"

    resp = ssm.get_parameters(Names=[token_param, chat_param], WithDecryption=True)
    values = {p["Name"]: p["Value"] for p in resp.get("Parameters", [])}

    token = values.get(token_param, "").strip()
    chat_id = values.get(chat_param, "").strip()
    if token and chat_id:
        _CACHE["token"] = token
        _CACHE["chat_id"] = chat_id
    return token, chat_id


def _format_message(record: dict) -> str:
    env = html.escape(os.environ["ENV"].upper())
    sns = record.get("Sns", {})
    subject = html.escape(sns.get("Subject") or "AWS Alert")
    raw_msg = sns.get("Message", "")

    try:
        alarm = json.loads(raw_msg)
        if "AlarmName" in alarm:
            state = alarm.get("NewStateValue", "UNKNOWN")
            icon = "🚨" if state == "ALARM" else "✅"
            name = html.escape(str(alarm.get("AlarmName", "")))
            region = html.escape(str(alarm.get("Region", os.environ.get("AWS_REGION", ""))))
            reason = html.escape(str(alarm.get("NewStateReason", "N/A")))
            return (
                f"{icon} <b>TA Admin {env} — {html.escape(state)}</b>\n"
                f"<b>Alarm:</b> <code>{name}</code>\n"
                f"<b>Region:</b> <code>{region}</code>\n"
                f"<b>Reason:</b> {reason}"
            )
    except (json.JSONDecodeError, TypeError):
        pass

    return f"🔔 <b>TA Admin {env} — {subject}</b>\n{html.escape(raw_msg[:3000])}"


def handler(event, _context):
    token, chat_id = _get_telegram_config()
    if not token or not chat_id:
        print("Telegram SSM params not configured yet; skipping notification.")
        return {"skipped": True}

    url = f"https://api.telegram.org/bot{token}/sendMessage"
    for record in event.get("Records", []):
        payload = json.dumps(
            {
                "chat_id": chat_id,
                "text": _format_message(record),
                "parse_mode": "HTML",
                "disable_web_page_preview": True,
            }
        ).encode("utf-8")
        req = urllib.request.Request(
            url, data=payload, headers={"Content-Type": "application/json"}
        )
        with urllib.request.urlopen(req, timeout=8) as res:
            if res.status >= 300:
                raise RuntimeError(f"Telegram API returned HTTP {res.status}")

    return {"sent": len(event.get("Records", []))}
