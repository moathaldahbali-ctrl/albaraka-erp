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
function getBalancesList(financials) {
  return Array.isArray(financials?.balances_by_currency) && financials.balances_by_currency.length > 0
    ? financials.balances_by_currency
    : [
        {
          currency_code: financials?.currency_code || 'YER',
          symbol: financials?.currency_symbol || 'ر.ي',
          balance: financials?.remaining_balance ?? 0,
        },
      ];
}
function renderInvoiceBalances(financials) {
  const list = getBalancesList(financials);
  return list
    .map(
      (b) =>
        `<div class="bal-row"><span>إجمالي الرصيد المتبقي${list.length > 1 ? ` (${esc(b.currency_code)})` : ''}</span><strong><bdi dir="ltr">${fmtNum(b.balance)}</bdi> ${esc(b.symbol)}</strong></div>`
    )
    .join('');
}
function renderVoucherBalances(financials) {
  const list = getBalancesList(financials);
  return list
    .map(
      (b) =>
        `<div class="v-bal-pill"><span class="muted">الرصيد المتبقي${list.length > 1 ? ` (${esc(b.currency_code)})` : ''}:</span> <strong class="bal-val"><bdi dir="ltr">${fmtNum(b.balance)}</bdi> ${esc(b.symbol)}</strong></div>`
    )
    .join('');
}
function renderInvoiceOrReturn(snap, p) {
  const isReturn = snap.doc_type === 'sales_return';
  const accent = isReturn ? '#9B1C31' : '#0B6B4F';
  const accentSoft = isReturn ? '#FEF2F2' : '#F0FDF4';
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
        <td class="col-item">
          <div class="item-name">${esc(it.name)}</div>
          ${it.unit_name ? `<div class="item-unit">الوحدة: ${esc(it.unit_name)}</div>` : ''}
        </td>
        <td class="col-qty bold">${esc(it.qty)} ${esc(it.unit_name || '')}</td>
        <td class="col-price"><bdi dir="ltr">${fmtNum(it.unit_price)}</bdi></td>
        <td class="col-total bold"><bdi dir="ltr">${fmtNum(it.line_total)}</bdi></td>
      </tr>`
    )
    .join('');
  return `
    <div class="sheet invoice-sheet" style="--accent:${accent};--accent-soft:${accentSoft}">
      <div class="top-bar"></div>
      <div class="gold-line"></div>
      ${snap.doc_status !== 'active' ? `<div class="void-banner">مستند ملغى / معكوس ${snap.void_reason ? `— ${esc(snap.void_reason)}` : ''}</div>` : ''}
      <div class="inv-header">
        <div class="col-company">
          <div class="brand-row">
            ${renderLogo(company.name)}
            <div class="brand-info">
              <div class="brand-title-line">
                <span class="brand-name">${esc(company.name || 'بقالة وبهارات البركة')}</span>
                ${company.branch_badge ? `<span class="badge-gold">${esc(company.branch_badge)}</span>` : ''}
              </div>
              <div class="muted xs">${esc(company.address || '')}${company.phone ? ` &nbsp;|&nbsp; هاتف: ${ltrCode(company.phone)}` : ''}</div>
            </div>
          </div>
          <div class="customer-box">
            <div class="cust-row">
              <span><span class="muted">العميل:</span> <strong>${esc(customer.name || snap.party_name)}</strong></span>
              ${customer.phone ? `<span><span class="muted">جوال:</span> <strong>${ltrCode(customer.phone)}</strong></span>` : ''}
            </div>
            <div class="cust-row xs muted">
              <span>الفرع: <strong class="dark">${esc(meta.branch_name || '-')}</strong></span>
              <span>المستودع: <strong class="dark">${esc(meta.warehouse_name || '-')}</strong></span>
            </div>
          </div>
        </div>
        <div class="col-meta">
          <h1 class="doc-title">${esc(meta.doc_title_ar || (isReturn ? 'فاتورة مردود مبيعات' : 'فاتورة مبيعات'))}</h1>
          <table class="meta-table">
            <tr><th>رقم الفاتورة</th><td class="bold">${ltrCode(snap.doc_no, '#')}</td></tr>
            <tr><th>الوقت والتاريخ</th><td>${ltrCode(meta.issued_at || snap.created_at)}</td></tr>
            <tr><th>الدفع / العملة</th><td class="bold">${esc(meta.payment_mode_ar || '-')} (${esc(fin.currency_code || snap.currency_code)})</td></tr>
            ${meta.original_invoice_no ? `<tr><th>مرجع الفاتورة</th><td class="bold">${ltrCode(meta.original_invoice_no, '#')}</td></tr>` : ''}
            <tr><th>${esc(staff.role_label_ar || 'الكاشير / المندوب')}</th><td class="bold">${esc(staff.name || '-')}</td></tr>
          </table>
        </div>
      </div>
      <table class="items-table">
        <thead>
          <tr>
            <th class="col-item">المنتج / الخدمة</th>
            <th class="col-qty">الكمية</th>
            <th class="col-price">سعر الوحدة</th>
            <th class="col-total">الإجمالي</th>
          </tr>
        </thead>
        <tbody>${rowsHtml}</tbody>
      </table>
      <div class="totals-wrap">
        <div class="totals-card">
          <div class="total-primary">
            <span>${isReturn ? 'صافي المردود المخصوم' : 'صافي الإجمالي المستحق'}</span>
            <strong><bdi dir="ltr">${fmtNum(fin.net_total ?? snap.net_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</strong>
          </div>
          ${Number(fin.paid_amount || 0) > 0 ? `<div class="total-sub"><span>المدفوع</span><strong><bdi dir="ltr">${fmtNum(fin.paid_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</strong></div>` : ''}
          <div class="total-balances">${renderInvoiceBalances(fin)}</div>
        </div>
      </div>
      ${
        terms.length > 0
          ? `<div class="terms-box"><div class="bold xs dark">شروط وأحكام معتمدة:</div><ul>${terms.map((t) => `<li>${esc(t)}</li>`).join('')}</ul></div>`
          : ''
      }
      <div class="doc-footer">
        <div class="disclaimer">${esc(p.footer?.auto_disclaimer || 'تم إصدار هذه الفاتورة إلكترونياً من نظام البركة ولا تحتاج إلى توقيع أو ختم.')}</div>
        ${company.phone ? `<div class="xs muted">للتواصل والدعم: ${ltrCode(company.phone)}</div>` : ''}
      </div>
    </div>`;
}
function renderVoucher(snap, p) {
  const isPayment = snap.doc_type === 'payment_voucher';
  const accent = isPayment ? '#9B1C31' : '#0B6B4F';
  const accentSoft = isPayment ? '#FEF2F2' : '#F0FDF4';
  const meta = p.meta || {};
  const company = p.company || {};
  const body = p.body || {};
  const fin = p.financials || {};
  const staff = p.staff || {};
  return `
    <div class="sheet voucher-sheet" style="--accent:${accent};--accent-soft:${accentSoft}">
      ${snap.doc_status !== 'active' ? `<div class="void-banner">سند ملغى / معكوس ${snap.void_reason ? `— ${esc(snap.void_reason)}` : ''}</div>` : ''}
      <div class="v-header">
        <div class="v-company">
          <div class="brand-row">
            ${renderLogo(company.name)}
            <div class="brand-info">
              <div class="brand-name v-brand-name">${esc(company.name || 'بقالة وبهارات البركة')}</div>
              ${company.branch_badge ? `<span class="badge-gold">${esc(company.branch_badge)}</span>` : ''}
              <div class="xs muted">${esc(company.address || '')}${company.phone ? ` | هاتف: ${ltrCode(company.phone)}` : ''}</div>
            </div>
          </div>
        </div>
        <div class="v-center">
          <div class="v-badge">${esc(meta.doc_title_ar || (isPayment ? 'سند صرف مالي' : 'سند قبض مالي'))}</div>
        </div>
        <div class="v-meta">
          <div><span class="muted">الفرع:</span> <strong>${esc(meta.branch_name || '-')}</strong></div>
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
          <span class="muted bold">مبلغاً وقدره:</span>
          <span class="amount-pill"><bdi dir="ltr">${fmtNum(body.amount ?? snap.net_amount)}</bdi> ${esc(fin.currency_symbol || snap.currency_code)}</span>
        </div>
        <div class="v-amount-left">
          <div class="method-pill">${esc(body.payment_method_ar || 'نقداً (كاش)')}${body.reference_no ? ` — مرجع: ${ltrCode(body.reference_no)}` : ''}</div>
          <div class="v-balances-stack">${renderVoucherBalances(fin)}</div>
        </div>
      </div>
      <div class="v-desc-line">
        <span class="muted bold">وذلك عن:</span>
        <span class="v-desc-text">${esc(body.description || '-')}</span>
      </div>
      <div class="v-sign-row">
        <div class="v-sign-box">
          <div class="xs muted">${isPayment ? 'الصارف' : 'المستلم'}</div>
          <div class="v-sign-name">${esc(staff.name || '-')}</div>
        </div>
      </div>
      <div class="doc-footer v-footer">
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
        <td class="nowrap">${ltrCode(e.date)}</td>
        <td class="bold nowrap">${ltrCode(e.doc_no, '#')}</td>
        <td>${esc(e.description)}</td>
        <td class="col-price"><bdi dir="ltr">${fmtNum(e.debit)}</bdi></td>
        <td class="col-price"><bdi dir="ltr">${fmtNum(e.credit)}</bdi></td>
        <td class="col-total bold"><bdi dir="ltr">${fmtNum(e.running_balance)}</bdi></td>
      </tr>`
    )
    .join('');
  return `
    <div class="sheet invoice-sheet" style="--accent:#0B6B4F;--accent-soft:#F0FDF4">
      <div class="top-bar"></div>
      <div class="gold-line"></div>
      <div class="inv-header">
        <div class="col-company">
          <div class="brand-row">
            ${renderLogo(company.name)}
            <div class="brand-info">
              <div class="brand-title-line">
                <span class="brand-name">${esc(company.name || 'بقالة وبهارات البركة')}</span>
                ${company.branch_badge ? `<span class="badge-gold">${esc(company.branch_badge)}</span>` : ''}
              </div>
              <div class="xs muted">${esc(company.address || '')}${company.phone ? ` &nbsp;|&nbsp; هاتف: ${ltrCode(company.phone)}` : ''}</div>
            </div>
          </div>
          <div class="customer-box">
            <div class="cust-row"><span><span class="muted">العميل:</span> <strong>${esc(customer.name || snap.party_name)}</strong></span></div>
            <div class="cust-row xs muted">
              <span>الفترة: من ${ltrCode(body.period_from || '-')} إلى ${ltrCode(body.period_to || '-')}</span>
              <span>العملة: <strong class="dark">${esc(fin.currency_code || snap.currency_code)}</strong></span>
            </div>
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
            <th class="col-price">مدين</th>
            <th class="col-price">دائن</th>
            <th class="col-total">الرصيد</th>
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
  <meta name="viewport" content="width=880" />
  <title>${esc(ogTitle)}</title>
  <meta property="og:title" content="${esc(ogTitle)}" />
  <meta property="og:description" content="${esc(ogDesc)}" />
  <meta property="og:type" content="website" />
  ${publicLogoUrl ? `<meta property="og:image" content="${esc(publicLogoUrl)}" />` : ''}
  <link href="https://fonts.googleapis.com/css2?family=Cairo:wght@400;600;700;800&display=swap" rel="stylesheet" />
  <style>
    * { box-sizing: border-box; }
    body { margin: 0; padding: 22px 24px 44px; font-family: 'Cairo', Tahoma, Arial, sans-serif; background: #f1f5f9; color: #1e293b; -webkit-font-smoothing: antialiased; }
    .toolbar { width: 820px; margin: 0 auto 14px; display: flex; justify-content: center; gap: 10px; }
    .btn-pdf { background: #dc2626; color: #fff; border: none; border-radius: 6px; padding: 8px 22px; font-family: inherit; font-weight: 700; font-size: 13.5px; cursor: pointer; box-shadow: 0 2px 6px rgba(220,38,38,.25); }
    .btn-pdf:hover { background: #b91c1c; }
    .sheet { width: 820px; margin: 0 auto; background: #fff; border-radius: 8px; box-shadow: 0 6px 24px rgba(15,23,42,.08); overflow: hidden; padding: 28px 34px 24px; position: relative; }
    .top-bar { position: absolute; top: 0; left: 0; right: 0; height: 5px; background: var(--accent, #0B6B4F); }
    .gold-line { position: absolute; top: 5px; left: 0; right: 0; height: 2px; background: #C8A24A; }
    .void-banner { background: #fee2e2; color: #991b1b; border: 1px solid #ef4444; text-align: center; padding: 8px; border-radius: 6px; font-weight: 800; font-size: 13.5px; margin-bottom: 16px; }
    .muted { color: #64748b; }
    .dark { color: #0f172a; }
    .xs { font-size: 11.5px; }
    .bold { font-weight: 700; }
    .nowrap { white-space: nowrap; }
    .ltr-code { unicode-bidi: isolate; display: inline-block; }
    .inv-header { display: flex; justify-content: space-between; align-items: flex-start; gap: 28px; flex-wrap: nowrap; margin-bottom: 22px; }
    .col-company { flex: 1 1 56%; min-width: 0; }
    .col-meta { flex: 0 0 38%; }
    .brand-row { display: flex; align-items: center; gap: 12px; }
    .brand-logo { width: 56px; height: 56px; object-fit: contain; border-radius: 8px; border: 1px solid #e5d29c; background: #fff; padding: 2px; flex-shrink: 0; }
    .brand-info { min-width: 0; }
    .brand-title-line { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; margin-bottom: 3px; }
    .brand-name { font-size: 18px; font-weight: 800; color: var(--accent, #0B6B4F); line-height: 1.25; }
    .badge-gold { display: inline-block; background: #faf6eb; color: #7a5c12; border: 1px solid #e5d29c; border-radius: 4px; padding: 1px 9px; font-size: 11px; font-weight: 700; white-space: nowrap; }
    .customer-box { margin-top: 12px; padding: 10px 14px; border: 1px solid #e2e8f0; border-right: 3px solid var(--accent, #0B6B4F); border-radius: 6px; background: #f8fafc; font-size: 12.5px; line-height: 1.7; }
    .cust-row { display: flex; justify-content: space-between; align-items: center; gap: 16px; flex-wrap: nowrap; }
    .doc-title { margin: 0 0 10px; font-size: 22px; font-weight: 800; color: #0f172a; text-align: left; line-height: 1.2; }
    .meta-table { width: 100%; border-collapse: collapse; font-size: 12px; }
    .meta-table th, .meta-table td { border-bottom: 1px solid #eef2f6; padding: 5px 4px; }
    .meta-table tr:last-child th, .meta-table tr:last-child td { border-bottom: none; }
    .meta-table th { color: #64748b; text-align: right; font-weight: 600; width: 42%; white-space: nowrap; }
    .meta-table td { color: #0f172a; text-align: left; white-space: nowrap; }
    .items-table { width: 100%; border-collapse: collapse; margin-bottom: 22px; font-size: 13px; }
    .items-table thead th { background: #1e293b; color: #fff; padding: 10px 14px; font-weight: 700; font-size: 12.5px; }
    .items-table thead th:first-child { border-top-right-radius: 6px; }
    .items-table thead th:last-child { border-top-left-radius: 6px; }
    .items-table tbody td { border-bottom: 1px solid #eef2f6; padding: 11px 14px; vertical-align: middle; }
    .items-table tbody tr:nth-child(even) { background: #fcfcfd; }
    .col-item { text-align: right; width: 48%; }
    .col-qty { text-align: center; width: 16%; white-space: nowrap; }
    .col-price { text-align: left; width: 18%; white-space: nowrap; }
    .col-total { text-align: left; width: 18%; white-space: nowrap; }
    .item-name { font-weight: 700; font-size: 13px; color: #0f172a; line-height: 1.4; }
    .item-unit { font-size: 11px; color: #64748b; margin-top: 2px; }
    .totals-wrap { display: flex; justify-content: flex-end; margin-bottom: 20px; }
    .totals-card { width: 390px; border: 1px solid #e2e8f0; border-radius: 8px; overflow: hidden; }
    .total-primary { background: var(--accent, #0B6B4F); color: #fff; padding: 11px 18px; display: flex; justify-content: space-between; align-items: center; gap: 12px; font-size: 14px; font-weight: 700; }
    .total-primary strong { font-size: 17px; font-weight: 800; white-space: nowrap; }
    .total-sub { padding: 8px 18px; display: flex; justify-content: space-between; gap: 12px; border-bottom: 1px solid #e2e8f0; font-size: 13px; background: #fff; }
    .total-balances { padding: 9px 18px; background: var(--accent-soft, #F0FDF4); font-size: 13px; }
    .bal-row { display: flex; justify-content: space-between; align-items: center; gap: 16px; padding: 2px 0; color: #334155; }
    .bal-row strong { color: #0f172a; font-weight: 800; white-space: nowrap; }
    .terms-box { border-top: 1px solid #e2e8f0; padding-top: 10px; font-size: 11px; color: #64748b; line-height: 1.65; }
    .terms-box ul { margin: 4px 0 0; padding-right: 16px; }
    .doc-footer { margin-top: 14px; padding-top: 10px; border-top: 1px dashed #e2e8f0; text-align: center; line-height: 1.7; }
    .disclaimer { font-size: 11.5px; font-weight: 700; color: var(--accent, #0B6B4F); }
    /* Voucher Layout */
    .voucher-sheet { border: 2px solid var(--accent, #0B6B4F); box-shadow: inset 0 0 0 3px #fff, inset 0 0 0 4px #e5d29c, 0 6px 24px rgba(15,23,42,.08); padding: 24px 32px 20px; }
    .v-header { display: flex; justify-content: space-between; align-items: flex-start; gap: 16px; flex-wrap: nowrap; border-bottom: 1px solid #e2e8f0; padding-bottom: 14px; margin-bottom: 16px; }
    .v-company { flex: 1 1 38%; min-width: 0; }
    .v-brand-name { font-size: 16.5px; margin-bottom: 2px; }
    .v-center { flex: 0 0 auto; padding-top: 8px; }
    .v-badge { background: var(--accent, #0B6B4F); color: #fff; padding: 6px 24px; border-radius: 6px; font-weight: 800; font-size: 14.5px; border-bottom: 2px solid #C8A24A; white-space: nowrap; }
    .v-meta { flex: 0 1 32%; text-align: left; font-size: 12px; line-height: 1.85; white-space: nowrap; }
    .v-party-line { padding: 10px 4px 12px; border-bottom: 1px solid #f1f5f9; font-size: 14px; display: flex; align-items: baseline; gap: 10px; }
    .party-val { font-size: 16px; color: #0f172a; }
    .v-amount-box { margin: 14px 0; padding: 14px 18px; background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 8px; display: flex; justify-content: space-between; align-items: center; gap: 16px; flex-wrap: nowrap; }
    .v-amount-right { display: flex; align-items: center; gap: 12px; white-space: nowrap; }
    .amount-pill { display: inline-block; padding: 7px 22px; border: 1.5px dashed var(--accent, #0B6B4F); border-radius: 6px; background: var(--accent-soft, #F0FDF4); color: var(--accent, #0B6B4F); font-size: 18px; font-weight: 800; }
    .v-amount-left { display: flex; flex-direction: column; align-items: flex-end; gap: 7px; }
    .method-pill { display: inline-block; padding: 4px 14px; background: #fff; border: 1px solid #cbd5e1; border-radius: 5px; font-size: 12px; font-weight: 700; color: #334155; white-space: nowrap; }
    .v-balances-stack { display: flex; flex-direction: column; align-items: flex-end; gap: 4px; }
    .v-bal-pill { background: #fff; border: 1px solid #e2e8f0; border-radius: 5px; padding: 4px 14px; font-size: 12.5px; white-space: nowrap; }
    .v-bal-pill .bal-val { color: #b91c1c; font-weight: 800; margin-right: 4px; }
    .v-desc-line { padding: 10px 4px 16px; border-bottom: 1px solid #f1f5f9; font-size: 13.5px; display: flex; gap: 10px; }
    .v-desc-text { color: #0f172a; }
    .v-sign-row { display: flex; justify-content: flex-end; margin-top: 22px; }
    .v-sign-box { text-align: center; min-width: 170px; border-top: 1px solid #cbd5e1; padding-top: 6px; }
    .v-sign-name { font-weight: 800; font-size: 13.5px; color: var(--accent, #0B6B4F); margin-top: 2px; }
    .v-footer { margin-top: 16px; border-top: none; padding-top: 4px; }
    @page { size: A4; margin: 10mm; }
    @media print {
      body { background: #fff; padding: 0; }
      .toolbar { display: none !important; }
      .sheet { box-shadow: none; width: 100%; border-radius: 0; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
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