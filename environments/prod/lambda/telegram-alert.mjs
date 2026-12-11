import { GetParametersCommand, SSMClient } from "@aws-sdk/client-ssm";

const ssm = new SSMClient({});
const cache = { token: "", chatId: "" };

const escapeHtml = (value) =>
  String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;");

async function getTelegramConfig() {
  if (cache.token && cache.chatId) return cache;

  const env = process.env.ENV;
  const tokenParam = `/ta-admin-infra/${env}/TELEGRAM_BOT_TOKEN`;
  const chatParam = `/ta-admin-infra/${env}/TELEGRAM_CHAT_ID`;

  const res = await ssm.send(
    new GetParametersCommand({
      Names: [tokenParam, chatParam],
      WithDecryption: true,
    })
  );

  const values = Object.fromEntries(
    (res.Parameters ?? []).map((p) => [p.Name, (p.Value ?? "").trim()])
  );

  if (values[tokenParam] && values[chatParam]) {
    cache.token = values[tokenParam];
    cache.chatId = values[chatParam];
  }
  return cache;
}

function formatMessage(record) {
  const env = escapeHtml((process.env.ENV ?? "prod").toUpperCase());
  const sns = record.Sns ?? {};
  const subject = escapeHtml(sns.Subject || "AWS Alert");
  const raw = sns.Message ?? "";

  try {
    const alarm = JSON.parse(raw);
    if (alarm && alarm.AlarmName) {
      const state = alarm.NewStateValue ?? "UNKNOWN";
      const icon = state === "ALARM" ? "🚨" : "✅";
      return [
        `${icon} <b>TA Admin ${env} — ${escapeHtml(state)}</b>`,
        `<b>Alarm:</b> <code>${escapeHtml(alarm.AlarmName)}</code>`,
        `<b>Region:</b> <code>${escapeHtml(alarm.Region ?? process.env.AWS_REGION ?? "")}</code>`,
        `<b>Reason:</b> ${escapeHtml(alarm.NewStateReason ?? "N/A")}`,
      ].join("\n");
    }
  } catch {
    // Non-JSON SNS message (e.g. manual test publish)
  }

  return `🔔 <b>TA Admin ${env} — ${subject}</b>\n${escapeHtml(raw.slice(0, 3000))}`;
}

export async function handler(event) {
  const { token, chatId } = await getTelegramConfig();
  if (!token || !chatId) {
    console.log("Telegram SSM params not configured yet; skipping notification.");
    return { skipped: true };
  }

  const url = `https://api.telegram.org/bot${token}/sendMessage`;
  const records = event.Records ?? [];

  for (const record of records) {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        chat_id: chatId,
        text: formatMessage(record),
        parse_mode: "HTML",
        disable_web_page_preview: true,
      }),
      signal: AbortSignal.timeout(8000),
    });

    if (!res.ok) {
      throw new Error(`Telegram API returned HTTP ${res.status}: ${await res.text()}`);
    }
  }

  return { sent: records.length };
}
