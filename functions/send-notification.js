// Nhost Function: POST /v1/send-notification
// Hybrid Dispatcher: WhatsApp Cloud API + Generic/Android HTTP SMS Gateway + Dry-Run Mode
function resolveAuthUrl() {
  if (process.env.NHOST_AUTH_URL) {
    return process.env.NHOST_AUTH_URL.replace(/\/+$/, '');
  }
  const sub = process.env.NHOST_SUBDOMAIN;
  const reg = process.env.NHOST_REGION;
  if (sub && reg) {
    return `https://${sub}.auth.${reg}.nhost.run/v1`;
  }
  return '';
}
async function verifyCallerJwt(authHeader) {
  if (!authHeader || !authHeader.startsWith('Bearer ')) {
    return { ok: false, status: 401, error: 'Missing Bearer token' };
  }
  const authUrl = resolveAuthUrl();
  if (!authUrl) {
    return { ok: false, status: 500, error: 'NHOST_AUTH_URL is not configured' };
  }
  const res = await fetch(`${authUrl}/user`, {
    method: 'GET',
    headers: { Authorization: authHeader },
  });
  if (!res.ok) {
    return { ok: false, status: 401, error: 'Invalid or expired JWT' };
  }
  const user = await res.json();
  return { ok: true, user };
}
async function sendViaWhatsAppCloud({ phoneE164, messageBody, docNo, publicUrl }) {
  const token = process.env.WHATSAPP_CLOUD_TOKEN;
  const phoneNumberId = process.env.WHATSAPP_PHONE_NUMBER_ID;
  const apiVersion = process.env.WHATSAPP_API_VERSION || 'v21.0';
  const templateName = process.env.WHATSAPP_TEMPLATE_NAME || '';
  if (!token || !phoneNumberId) {
    throw new Error('WhatsApp Cloud API env vars not configured');
  }
  const endpoint = `https://graph.facebook.com/${apiVersion}/${phoneNumberId}/messages`;
  const body = templateName
    ? {
        messaging_product: 'whatsapp',
        to: phoneE164,
        type: 'template',
        template: {
          name: templateName,
          language: { code: process.env.WHATSAPP_TEMPLATE_LANG || 'ar' },
          components: [
            {
              type: 'body',
              parameters: [
                { type: 'text', text: String(docNo || '') },
                { type: 'text', text: String(publicUrl || '') },
              ],
            },
          ],
        },
      }
    : {
        messaging_product: 'whatsapp',
        to: phoneE164,
        type: 'text',
        text: { preview_url: true, body: messageBody },
      };
  const res = await fetch(endpoint, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    throw new Error(`WhatsApp HTTP ${res.status}: ${JSON.stringify(data)}`);
  }
  const msgId = data?.messages?.[0]?.id;
  if (!msgId) {
    throw new Error(`WhatsApp missing message id: ${JSON.stringify(data)}`);
  }
  return { provider: 'whatsapp_cloud', provider_message_id: msgId };
}
async function sendViaHttpSms({ phoneE164, messageBody, idempotencyKey }) {
  const gatewayUrl = process.env.SMS_GATEWAY_URL;
  const apiKey = process.env.SMS_API_KEY || '';
  const senderId = process.env.SMS_SENDER_ID || 'AlBaraka';
  if (!gatewayUrl) {
    throw new Error('SMS_GATEWAY_URL is not configured');
  }
  const isTextBee = gatewayUrl.toLowerCase().includes('textbee');
  const headers = { 'Content-Type': 'application/json' };
  if (apiKey) {
    if (isTextBee) {
      headers['x-api-key'] = apiKey.trim();
    } else {
      headers['Authorization'] = `Bearer ${apiKey.trim()}`;
      headers['X-API-Key'] = apiKey.trim();
    }
  }
  const cleanDigits = String(phoneE164).replace(/^\+/, '');
  const textBeeRecipient = /^967\d{9}$/.test(cleanDigits)
    ? cleanDigits.slice(3)
    : `+${cleanDigits}`;
  let finalSmsBody = messageBody;
  if (isTextBee) {
    const urlMatch = String(messageBody).match(/https?:\/\/\S+/);
    if (urlMatch) {
      const longUrl = urlMatch[0];
      const docMatch = String(messageBody).match(/#(\S+)/);
      const amtMatch = String(messageBody).match(/بقيمة\s+([^\n]+)/);
      const docNo = docMatch ? docMatch[1] : '';
      const amtNum = amtMatch ? amtMatch[1].replace(/[^\d.,]/g, '') : '';
      let shortUrl = '';
      const cuttlyKey = (process.env.CUTTLY_API_KEY || '').trim();
      if (cuttlyKey) {
        try {
          const ac = new AbortController();
          const t = setTimeout(() => ac.abort(), 4000);
          const cRes = await fetch(
            `https://cutt.ly/api/api.php?key=${encodeURIComponent(cuttlyKey)}&short=${encodeURIComponent(longUrl)}`,
            { signal: ac.signal }
          );
          clearTimeout(t);
          if (cRes.ok) {
            const cData = await cRes.json();
            if (cData && cData.url && cData.url.status === 7 && cData.url.shortLink) {
              shortUrl = String(cData.url.shortLink).trim();
            }
          }
        } catch (_) {}
      }
      if (!shortUrl) {
        try {
          const ac = new AbortController();
          const t = setTimeout(() => ac.abort(), 3000);
          const sRes = await fetch(
            `https://v.gd/create.php?format=simple&url=${encodeURIComponent(longUrl)}`,
            { signal: ac.signal }
          );
          clearTimeout(t);
          if (sRes.ok) {
            const txt = (await sRes.text()).trim();
            if (txt.startsWith('http') && txt.length <= 35) shortUrl = txt;
          }
        } catch (_) {}
      }
      if (shortUrl) {
        const rawMsg = String(messageBody);
        const docLabel = rawMsg.includes('مردود')
          ? 'مردود'
          : rawMsg.includes('سند قبض')
            ? 'سند قبض'
            : rawMsg.includes('سند صرف')
              ? 'سند صرف'
              : rawMsg.includes('كشف حساب')
                ? 'كشف حساب'
                : 'فاتورة';
        const refPart = `${docNo ? '#' + docNo : ''}${amtNum ? ': ' + amtNum : ''}`;
        const opt1 = `بقالة وبهارات البركة\n${docLabel} ${refPart}\n${shortUrl}`;
        const opt2 = `بقالة وبهارات البركة\n${refPart}\n${shortUrl}`;
        const opt3 = `البركة ${docLabel} ${refPart}\n${shortUrl}`;
        finalSmsBody = opt1.length <= 70 ? opt1 : (opt2.length <= 70 ? opt2 : opt3);
      } else {
        finalSmsBody = `AlBaraka${docNo ? ' #' + docNo : ''}${amtNum ? ' ' + amtNum + ' YER' : ''}\n${longUrl}`;
      }
    }
  }
  const payload = isTextBee
    ? {
        recipients: [textBeeRecipient],
        message: finalSmsBody,
      }
    : {
        to: phoneE164,
        sender: senderId,
        message: messageBody,
        idempotency_key: idempotencyKey,
      };
  const res = await fetch(gatewayUrl, {
    method: 'POST',
    headers,
    body: JSON.stringify(payload),
  });
  const rawText = await res.text();
  if (!res.ok) {
    throw new Error(`SMS Gateway HTTP ${res.status}: ${rawText}`);
  }
  let parsed = {};
  try {
    parsed = JSON.parse(rawText);
  } catch (_) {}
  const msgId =
    parsed?.message_id ||
    parsed?.id ||
    parsed?.data?.id ||
    `sms_${Date.now()}`;
  return { provider: 'http_sms', provider_message_id: String(msgId) };
}
export default async function handler(req, res) {
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method Not Allowed' });
  }
  try {
    const auth = await verifyCallerJwt(req.headers?.authorization || '');
    if (!auth.ok) {
      return res.status(auth.status).json({ error: auth.error });
    }
    const {
      idempotency_key: idempotencyKey,
      doc_no: docNo,
      phone_e164: phoneE164,
      channel,
      message_body: messageBody,
      public_url: publicUrl,
    } = req.body || {};
    if (!phoneE164 || !messageBody || !channel) {
      return res.status(400).json({ error: 'Missing required fields: phone_e164, channel, message_body' });
    }
    const dryRun = String(process.env.NOTIFICATION_DRY_RUN || 'true').toLowerCase() === 'true';
    if (dryRun) {
      return res.status(200).json({
        ok: true,
        dry_run: true,
        provider: `dry_run:${channel}`,
        provider_message_id: `dry_${Date.now()}_${String(idempotencyKey || 'msg').slice(0, 12)}`,
      });
    }
    if (channel === 'sms') {
      const smsRes = await sendViaHttpSms({ phoneE164, messageBody, idempotencyKey });
      return res.status(200).json({ ok: true, ...smsRes });
    }
    if (channel === 'whatsapp_link' || channel === 'whatsapp_pdf') {
      if (!process.env.WHATSAPP_ACCESS_TOKEN && process.env.SMS_GATEWAY_URL) {
        const smsRes = await sendViaHttpSms({ phoneE164, messageBody, idempotencyKey });
        return res.status(200).json({ ok: true, fallback_used: true, ...smsRes });
      }
      const waRes = await sendViaWhatsAppCloud({ phoneE164, messageBody, docNo, publicUrl });
      return res.status(200).json({ ok: true, ...waRes });
    }
    if (channel === 'whatsapp_then_sms') {
      try {
        const waRes = await sendViaWhatsAppCloud({ phoneE164, messageBody, docNo, publicUrl });
        return res.status(200).json({ ok: true, ...waRes });
      } catch (waErr) {
        console.warn('[send-notification] WhatsApp failed, falling back to SMS:', waErr.message);
        const smsRes = await sendViaHttpSms({ phoneE164, messageBody, idempotencyKey });
        return res.status(200).json({ ok: true, fallback_used: true, ...smsRes });
      }
    }
    return res.status(400).json({ error: `Unsupported channel: ${channel}` });
  } catch (err) {
    console.error('[send-notification] error:', err);
    return res.status(502).json({ error: err.message || 'Notification dispatch failed' });
  }
}