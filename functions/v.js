// Nhost Function: GET /v1/v?t=<public_token>
import { ALBARAKA_LOGO_DATA_URI } from './_shared/albaraka_logo.js';
function esc(val) {
  return String(val ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}
function fmtNum(val) {
  const n = Number(val ?? 0);
  if (!Number.isFinite(n)) return '0.00';
  return n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}
function ltrCode(val, prefix = '') {
  return `<bdi dir="ltr" class="ltr-code">${esc(prefix)}${esc(val)}</bdi>`;
}
function renderLogo(companyName) {
  return `<img class="brand-logo" src="${ALBARAKA_LOGO_DATA_URI}" alt="${esc(companyName || 'البركة')}" />`;
}
function renderBalancesList(financials) {
  const list =
    Array.isArray(financials?.balances_by_currency) && financials.balances_by_currency.length > 0
      ? financials.balances_by_currency
      : [
          {
            currency_code: financials?.currency_code || 'YER',
            symbol: financials?.currency_symbol || 'ر.ي',
            balance: financials?.remaining_balance ?? 0,
          },
        ];
  return list
    .map(
      (b) =>
        `<div class="bal-row"><span>الرصيد المتبقي (${esc(b.currency_code)}):</span> <strong><bdi dir="ltr">${fmtNum(b.balance)}</bdi> ${esc(b.symbol)}</strong></div>`
    )
    .join('');
}
function renderInvoiceOrReturn(snap, p) {
  const isReturn = snap.doc_type === 'sales_return';
  const accent = isReturn ? '#9B1C31' : '#0B6B4F';
  const meta = p.meta || {};
  const company = p.company || {};
  const customer = p.customer || {};
  const staff = p.staff || {};
  const fin = p.financials || {};
  const items = Array.isArray(p.body?.items) ? p.body.items : [];
  const terms = Array.isArray(p.footer?.terms) ? p.footer.terms : [];
  const rowsHtml = items
    .map(
      (it) => `
    <tr>
      <td>
        <div class="item-name">${esc(it.name)}</div>
        ${it.unit_name ? `<div class="item-unit">الوحدة: ${esc(it.unit_name)}</div>` : ''}
      </td>
      <td class="num bold">${esc(it.qty)} ${esc(it.unit_name || '')}</td>
      <td class="num"><bdi dir="ltr">${fmtNum(it.unit_price)}</bdi></td>
      <td class="num bold"><bdi dir="ltr">${fmtNum(it.line_total)}</bdi></td>
    </tr>`
    )
    .join('');
  return `
    <div class="sheet invoice-sheet" style="--accent:${accent}">
      <div class="top-bar"></div>
      <div class="gold-line"></div>
      ${snap.doc_status !== 'active' ? `<div class="void-banner">مستند ملغى / معكوس ${snap.void_reason ? `— ${esc(snap.void_reason)}` : ''}</div>` : ''}
      <div class="inv-header">
        <div class="col-company">
          <div class="brand-row">
            ${renderLogo(company.name)}
            <div>
              <div class="brand-name">${esc(company.name || 'بقالة وبهارات البركة')}</div>
              ${company.branch_badge ? `<span class="badge-gold">${esc(company.branch_badge)}</span>` : ''}
              <div class="muted small">${esc(company.address || '')}${company.phone ? ` | هاتف: ${ltrCode(company.phone)}` : ''}</div>
            </div>
          </div>
          <div class="customer-box">
            <div><span class="muted">العميل:</span> <strong>${esc(customer.name || snap.party_name)}</strong> ${customer.phone ? `<span class="sep">|</span> <span class="muted">جوال:</span> <strong>${ltrCode(customer.phone)}</strong>` : ''}</div>
            <div class="small muted">الفرع: ${esc(meta.branch_name || '-')} <span class="sep">|</span> المستودع: ${esc(meta.warehouse_name || '-')}</div>
          </div>
        </div>
        <div class="col-meta">
          <h1 class="doc-title">${esc(meta.doc_title_ar || (isReturn ? 'فاتورة مردود مبيعات' : 'فاتورة مبيعات'))}</h1>
          <table class="meta-table">
            <tr><th>رقم المستند</th><td class="bold">${ltrCode(snap.doc_no, '#')}</td></tr>
            <tr><th>الوقت والتاريخ</th><td>${ltrCode(meta.issued_at || snap.created_at)}</td></tr>
            <tr><th>الدفع / العملة</th><td class="bold">${esc(meta.payment_mode_ar || '-')} (${esc(fin.currency_code || snap.currency_code)})</td></tr>
            ${meta.original_invoice_no ? `<tr><th>مرجع الفاتورة</th><td class="bold">${ltrCode(meta.original_invoice_no, '#')}</td></tr>` : ''}
            <tr><th>${esc(staff.role_label_ar || 'الكاشير')}</th><td class="bold">${esc(staff.name || '-')}</td></tr>
          </table>
        </div>
      </div>
      <table class="items-table">
        <thead>
          <tr>
            <th>المنتج / الخدمة</th>
            <th class="num">الكمية</th>
            <th class="num">سعر الوحدة</th>
            <th class="num">الإجمالي</th>
          </tr>
        </thead>
        <tbody>${rowsHtml}</tbody>
      </table>
      <div class="totals-wrap">
        <div class="totals-card">
          <div class="total-primary">
            <span>${isReturn ? 'إجمالي المردود المخصوم' : 'صافي الإجمالي المستحق'}</span>
            <strong><bdi dir="ltr">${fmtNum(fin.net_total ?? snap.net_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</strong>
          </div>
          ${Number(fin.paid_amount || 0) > 0 ? `<div class="total-sub"><span>المدفوع:</span> <strong><bdi dir="ltr">${fmtNum(fin.paid_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</strong></div>` : ''}
          <div class="total-balances">${renderBalancesList(fin)}</div>
        </div>
      </div>
      ${
        terms.length > 0
          ? `<div class="terms-box"><div class="bold small">شروط وأحكام معتمدة:</div><ul>${terms.map((t) => `<li>${esc(t)}</li>`).join('')}</ul></div>`
          : ''
      }
      <div class="doc-footer">
        <div class="disclaimer">${esc(p.footer?.auto_disclaimer || 'تم إصدار هذه الفاتورة إلكترونياً من نظام البركة ولا تحتاج إلى توقيع أو ختم.')}</div>
        ${company.phone ? `<div class="small muted">للتواصل والدعم: ${ltrCode(company.phone)}</div>` : ''}
      </div>
    </div>`;
}
function renderVoucher(snap, p) {
  const isPayment = snap.doc_type === 'payment_voucher';
  const accent = isPayment ? '#9B1C31' : '#0B6B4F';
  const meta = p.meta || {};
  const company = p.company || {};
  const body = p.body || {};
  const fin = p.financials || {};
  const staff = p.staff || {};
  return `
    <div class="sheet voucher-sheet" style="--accent:${accent}">
      ${snap.doc_status !== 'active' ? `<div class="void-banner">سند ملغى / معكوس ${snap.void_reason ? `— ${esc(snap.void_reason)}` : ''}</div>` : ''}
      <div class="v-header">
        <div class="v-company brand-row">
          ${renderLogo(company.name)}
          <div>
            <div class="brand-name">${esc(company.name || 'بقالة وبهارات البركة')}</div>
            ${company.branch_badge ? `<span class="badge-gold">${esc(company.branch_badge)}</span>` : ''}
            <div class="small muted">${esc(company.address || '')}${company.phone ? ` | هاتف: ${ltrCode(company.phone)}` : ''}</div>
          </div>
        </div>
        <div class="v-badge">${esc(meta.doc_title_ar || (isPayment ? 'سند صرف مالي' : 'سند قبض مالي'))}</div>
        <div class="v-meta small">
          <div><span class="muted">الفرع:</span> ${esc(meta.branch_name || '-')}</div>
          <div><span class="muted">رقم السند:</span> <strong>${ltrCode(snap.doc_no, '#')}</strong></div>
          <div><span class="muted">التاريخ:</span> ${ltrCode(meta.issued_at || snap.created_at)}</div>
        </div>
      </div>
      <div class="v-party-line">
        <span class="muted">${esc(body.action_phrase_ar || (isPayment ? 'صرفنا للسيد/ة:' : 'استلمنا من السيد/ة:'))}</span>
        <strong class="party-val">${esc(p.customer?.name || snap.party_name)}</strong>
        <span class="muted">المحترم</span>
      </div>
      <div class="v-amount-box">
        <div class="v-amount-right">
          <span class="muted">مبلغاً وقدره:</span>
          <span class="amount-pill"><bdi dir="ltr">${fmtNum(body.amount ?? snap.net_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</span>
        </div>
        <div class="v-amount-left">
          <div class="method-pill">${esc(body.payment_method_ar || 'نقداً (كاش)')}${body.reference_no ? ` — مرجع: ${ltrCode(body.reference_no)}` : ''}</div>
          <div class="voucher-balances">${renderBalancesList(fin)}</div>
        </div>
      </div>
      <div class="v-desc-line">
        <span class="muted">وذلك عن:</span>
        <span>${esc(body.description || '-')}</span>
      </div>
      <div class="v-sign-row">
        <div class="v-sign-box">
          <div class="small muted">${isPayment ? 'الصارف' : 'المستلم'}</div>
          <div class="bold">${esc(staff.name || '-')}</div>
        </div>
      </div>
      <div class="doc-footer">
        <div class="disclaimer">${esc(p.footer?.auto_disclaimer || 'هذا الإشعار آلي ومعتمد من نظام البركة ولا يحتاج إلى توقيع أو ختم.')}</div>
      </div>
    </div>`;
}
function renderStatement(snap, p) {
  const company = p.company || {};
  const customer = p.customer || {};
  const body = p.body || {};
  const fin = p.financials || {};
  const entries = Array.isArray(body.entries) ? body.entries : [];
  const rowsHtml = entries
    .map(
      (e) => `
    <tr>
      <td>${ltrCode(e.date)}</td>
      <td class="bold">${ltrCode(e.doc_no, '#')}</td>
      <td>${esc(e.description)}</td>
      <td class="num"><bdi dir="ltr">${fmtNum(e.debit)}</bdi></td>
      <td class="num"><bdi dir="ltr">${fmtNum(e.credit)}</bdi></td>
      <td class="num bold"><bdi dir="ltr">${fmtNum(e.running_balance)}</bdi></td>
    </tr>`
    )
    .join('');
  return `
    <div class="sheet invoice-sheet" style="--accent:#0B6B4F">
      <div class="top-bar"></div>
      <div class="gold-line"></div>
      <div class="inv-header">
        <div class="col-company">
          <div class="brand-row">
            ${renderLogo(company.name)}
            <div>
              <div class="brand-name">${esc(company.name || 'بقالة وبهارات البركة')}</div>
              ${company.branch_badge ? `<span class="badge-gold">${esc(company.branch_badge)}</span>` : ''}
              <div class="small muted">${esc(company.address || '')}${company.phone ? ` | هاتف: ${ltrCode(company.phone)}` : ''}</div>
            </div>
          </div>
          <div class="customer-box">
            <div><span class="muted">العميل:</span> <strong>${esc(customer.name || snap.party_name)}</strong></div>
            <div class="small muted">الفترة: من ${ltrCode(body.period_from || '-')} إلى ${ltrCode(body.period_to || '-')} <span class="sep">|</span> العملة: <strong>${esc(fin.currency_code || snap.currency_code)}</strong></div>
          </div>
        </div>
        <div class="col-meta">
          <h1 class="doc-title">كشف حساب عميل</h1>
          <table class="meta-table">
            <tr><th>رقم الكشف</th><td class="bold">${ltrCode(snap.doc_no, '#')}</td></tr>
            <tr><th>الرصيد الافتتاحي</th><td class="bold"><bdi dir="ltr">${fmtNum(body.opening_balance)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</td></tr>
            <tr><th>إجمالي المدين</th><td><bdi dir="ltr">${fmtNum(body.total_debit)}</bdi></td></tr>
            <tr><th>إجمالي الدائن</th><td><bdi dir="ltr">${fmtNum(body.total_credit)}</bdi></td></tr>
          </table>
        </div>
      </div>
      <table class="items-table">
        <thead>
          <tr>
            <th>التاريخ</th>
            <th>المرجع</th>
            <th>البيان</th>
            <th class="num">مدين</th>
            <th class="num">دائن</th>
            <th class="num">الرصيد</th>
          </tr>
        </thead>
        <tbody>${rowsHtml}</tbody>
      </table>
      <div class="totals-wrap">
        <div class="totals-card">
          <div class="total-primary">
            <span>الرصيد الختامي (${esc(fin.currency_code || snap.currency_code)})</span>
            <strong><bdi dir="ltr">${fmtNum(body.closing_balance ?? snap.net_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</strong>
          </div>
        </div>
      </div>
      <div class="doc-footer">
        <div class="disclaimer">تم إصدار كشف الحساب إلكترونياً من نظام البركة ولا يحتاج إلى توقيع أو ختم.</div>
      </div>
    </div>`;
}
function renderHtmlPage(snap) {
  const p = snap.payload_json || {};
  const docTitle = p.meta?.doc_title_ar || 'مستند مالي';
  const companyName = p.company?.name || 'بقالة وبهارات البركة';
  const ogTitle = `${docTitle} #${snap.doc_no} - ${companyName}`;
  const ogDesc = `العميل: ${snap.party_name} | القيمة: ${fmtNum(snap.net_amount)} ${p.financials?.currency_symbol || snap.currency_code}`;
  const publicLogoUrl = process.env.PUBLIC_LOGO_URL || '';
  let contentHtml;
  if (snap.doc_type === 'receipt_voucher' || snap.doc_type === 'payment_voucher') {
    contentHtml = renderVoucher(snap, p);
  } else if (snap.doc_type === 'account_statement') {
    contentHtml = renderStatement(snap, p);
  } else {
    contentHtml = renderInvoiceOrReturn(snap, p);
  }
  return `<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>${esc(ogTitle)}</title>
  <meta property="og:title" content="${esc(ogTitle)}" />
  <meta property="og:description" content="${esc(ogDesc)}" />
  <meta property="og:type" content="website" />
  ${publicLogoUrl ? `<meta property="og:image" content="${esc(publicLogoUrl)}" />` : ''}
  <link href="https://fonts.googleapis.com/css2?family=Cairo:wght@400;600;700;800&display=swap" rel="stylesheet" />
  <style>
    * { box-sizing: border-box; }
    body { margin: 0; padding: 20px 12px 40px; font-family: 'Cairo', Tahoma, sans-serif; background: #f3f5f7; color: #1f2937; }
    .toolbar { max-width: 820px; margin: 0 auto 14px; display: flex; justify-content: center; gap: 10px; }
    .btn-pdf { background: #dc2626; color: #fff; border: none; border-radius: 6px; padding: 9px 22px; font-family: inherit; font-weight: 700; font-size: 14px; cursor: pointer; box-shadow: 0 2px 6px rgba(220,38,38,.25); }
    .btn-pdf:hover { background: #b91c1c; }
    .sheet { max-width: 820px; margin: 0 auto; background: #fff; border-radius: 10px; box-shadow: 0 6px 24px rgba(15,23,42,.08); overflow: hidden; padding: 28px 28px 24px; position: relative; }
    .top-bar { position: absolute; top: 0; left: 0; right: 0; height: 6px; background: var(--accent, #0B6B4F); }
    .gold-line { position: absolute; top: 6px; left: 0; right: 0; height: 2px; background: #C8A24A; }
    .voucher-sheet { border: 2px solid var(--accent, #0B6B4F); outline: 1px solid #C8A24A; outline-offset: -6px; }
    .void-banner { background: #fee2e2; color: #991b1b; border: 1px solid #ef4444; text-align: center; padding: 8px; border-radius: 6px; font-weight: 800; margin-bottom: 16px; }
    .inv-header { display: flex; justify-content: space-between; gap: 20px; flex-wrap: wrap; margin-bottom: 22px; }
    .col-company { flex: 1 1 340px; }
    .col-meta { flex: 0 1 280px; }
    .brand-row { display: flex; align-items: center; gap: 12px; }
    .brand-logo { width: 64px; height: 64px; object-fit: contain; border-radius: 10px; border: 1px solid #e5d29c; background: #fff; padding: 3px; flex-shrink: 0; }
    .brand-name { font-size: 20px; font-weight: 800; color: var(--accent, #0B6B4F); line-height: 1.25; }
    .badge-gold { display: inline-block; background: #faf6eb; color: #7a5c12; border: 1px solid #e5d29c; border-radius: 5px; padding: 1px 10px; font-size: 11.5px; font-weight: 700; margin: 4px 0; }
    .ltr-code { unicode-bidi: isolate; display: inline-block; }
    .muted { color: #64748b; }
    .small { font-size: 12.5px; }
    .bold { font-weight: 700; }
    .sep { margin: 0 6px; color: #cbd5e1; }
    .customer-box { margin-top: 12px; padding: 10px 14px; border: 1px dashed #cbd5e1; border-radius: 8px; background: #f8fafc; font-size: 13.5px; }
    .doc-title { margin: 0 0 10px; font-size: 23px; font-weight: 800; color: #0f172a; text-align: left; }
    .meta-table { width: 100%; border-collapse: collapse; font-size: 12.5px; }
    .meta-table th, .meta-table td { border: 1px solid #e2e8f0; padding: 6px 10px; }
    .meta-table th { background: #f8fafc; color: #475569; text-align: right; width: 42%; font-weight: 600; }
    .meta-table td { text-align: left; }
    .items-table { width: 100%; border-collapse: collapse; margin-bottom: 20px; font-size: 13.5px; }
    .items-table thead th { background: #0f172a; color: #fff; padding: 10px 12px; text-align: right; font-weight: 700; }
    .items-table tbody td { border-bottom: 1px solid #e2e8f0; padding: 10px 12px; vertical-align: top; }
    .items-table .num { text-align: left; white-space: nowrap; }
    .item-name { font-weight: 700; color: #0f172a; }
    .item-unit { font-size: 11.5px; color: #64748b; }
    .totals-wrap { display: flex; justify-content: flex-end; margin-bottom: 18px; }
    .totals-card { width: 100%; max-width: 370px; border: 1px solid #e2e8f0; border-radius: 10px; overflow: hidden; }
    .total-primary { background: var(--accent, #0B6B4F); color: #fff; padding: 12px 16px; display: flex; justify-content: space-between; align-items: center; gap: 12px; font-size: 16px; }
    .total-sub { padding: 8px 16px; display: flex; justify-content: space-between; gap: 12px; border-bottom: 1px solid #e2e8f0; font-size: 13.5px; }
    .total-balances { padding: 10px 16px; background: #f8fafc; font-size: 13.5px; }
    .bal-row { display: flex; justify-content: space-between; align-items: center; gap: 16px; padding: 3px 0; color: #b91c1c; }
    .terms-box { border-top: 1px solid #e2e8f0; padding-top: 12px; font-size: 11.5px; color: #475569; }
    .terms-box ul { margin: 4px 0 0; padding-right: 18px; }
    .doc-footer { margin-top: 16px; padding-top: 10px; border-top: 1px dashed #e2e8f0; text-align: center; }
    .disclaimer { font-size: 12px; font-weight: 700; color: var(--accent, #0B6B4F); }
    .v-header { display: flex; justify-content: space-between; align-items: center; gap: 14px; flex-wrap: wrap; border-bottom: 1px solid #e2e8f0; padding-bottom: 14px; margin-bottom: 16px; }
    .v-company { flex: 1 1 260px; }
    .v-badge { background: var(--accent, #0B6B4F); color: #fff; padding: 6px 20px; border-radius: 6px; font-weight: 800; font-size: 15px; border-bottom: 2px solid #C8A24A; }
    .v-meta { text-align: left; }
    .v-party-line { padding: 10px 0; border-bottom: 1px solid #f1f5f9; font-size: 15px; }
    .party-val { margin: 0 10px; font-size: 17px; color: #0f172a; }
    .v-amount-box { margin: 16px 0; padding: 14px 16px; background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 8px; display: flex; justify-content: space-between; align-items: center; gap: 14px; flex-wrap: wrap; }
    .amount-pill { display: inline-block; margin-right: 8px; padding: 6px 16px; border: 1.5px dashed var(--accent, #0B6B4F); border-radius: 6px; background: #fff; color: var(--accent, #0B6B4F); font-size: 18px; font-weight: 800; }
    .v-amount-left { min-width: 240px; }
    .method-pill { display: inline-block; padding: 4px 12px; background: #fff; border: 1px solid #cbd5e1; border-radius: 5px; font-size: 12.5px; font-weight: 700; margin-bottom: 8px; }
    .voucher-balances { font-size: 13px; background: #fff; border: 1px solid #f1f5f9; border-radius: 6px; padding: 6px 10px; }
    .v-desc-line { padding: 10px 0 18px; border-bottom: 1px solid #f1f5f9; font-size: 14px; }
    .v-sign-row { display: flex; justify-content: flex-end; margin-top: 18px; }
    .v-sign-box { text-align: center; min-width: 160px; border-top: 1px solid #cbd5e1; padding-top: 6px; }
    @page { size: A4; margin: 10mm; }
    @media print {
      body { background: #fff; padding: 0; }
      .toolbar { display: none !important; }
      .sheet { box-shadow: none; max-width: 100%; border-radius: 0; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
    }
  </style>
</head>
<body>
  <div class="toolbar">
    <button class="btn-pdf" onclick="window.print()">حفظ كـ PDF / طباعة</button>
  </div>
  ${contentHtml}
</body>
</html>`;
}
export default async function handler(req, res) {
  const token = String(req.query?.t || '').trim();
  if (!/^[A-Za-z0-9_-]{12,64}$/.test(token)) {
    res.status(400).setHeader('Content-Type', 'text/html; charset=utf-8');
    return res.send('<html dir="rtl"><body style="font-family:Tahoma;text-align:center;padding:40px">رابط المستند غير صالح.</body></html>');
  }
  const graphqlUrl = process.env.NHOST_GRAPHQL_URL;
  const adminSecret = process.env.NHOST_ADMIN_SECRET;
  try {
    const gqlRes = await fetch(graphqlUrl, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-hasura-admin-secret': adminSecret,
      },
      body: JSON.stringify({
        query: `
          query GetPublicSnapshot($token: String!) {
            public_document_snapshots_by_pk(public_token: $token) {
              public_token
              doc_type
              doc_no
              party_name
              currency_code
              net_amount
              doc_status
              void_reason
              payload_json
              created_at
            }
          }
        `,
        variables: { token },
      }),
    });
    const json = await gqlRes.json();
    const snap = json?.data?.public_document_snapshots_by_pk;
    if (!snap) {
      res.status(404).setHeader('Content-Type', 'text/html; charset=utf-8');
      return res.send('<html dir="rtl"><body style="font-family:Tahoma;text-align:center;padding:40px">المستند غير موجود أو انتهت صلاحيته.</body></html>');
    }
    res.status(200);
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.setHeader('Cache-Control', 'private, max-age=60');
    return res.send(renderHtmlPage(snap));
  } catch (err) {
    console.error('[view-document] error:', err);
    res.status(500).setHeader('Content-Type', 'text/html; charset=utf-8');
    return res.send('<html dir="rtl"><body style="font-family:Tahoma;text-align:center;padding:40px">تعذر تحميل المستند حالياً، يرجى المحاولة بعد قليل.</body></html>');
  }
}