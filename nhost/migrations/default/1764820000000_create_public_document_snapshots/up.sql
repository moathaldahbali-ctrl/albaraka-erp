CREATE TABLE IF NOT EXISTS public.public_document_snapshots (
  public_token TEXT PRIMARY KEY CHECK (length(trim(public_token)) >= 12),
  doc_type TEXT NOT NULL CHECK (
    doc_type IN (
      'sales_invoice',
      'sales_return',
      'receipt_voucher',
      'payment_voucher',
      'account_statement'
    )
  ),
  doc_source TEXT NOT NULL DEFAULT 'erp',
  doc_id TEXT NOT NULL,
  doc_no TEXT NOT NULL,
  customer_id TEXT,
  account_code TEXT,
  party_name TEXT NOT NULL,
  currency_code TEXT NOT NULL DEFAULT 'YER',
  exchange_rate NUMERIC(18, 6) NOT NULL DEFAULT 1.0,
  net_amount NUMERIC(18, 2) NOT NULL DEFAULT 0.0,
  snapshot_version INTEGER NOT NULL DEFAULT 1,
  doc_status TEXT NOT NULL DEFAULT 'active' CHECK (doc_status IN ('active', 'voided', 'reversed')),
  void_reason TEXT,
  payload_json JSONB NOT NULL,
  payload_sha256 TEXT NOT NULL,
  created_by TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_pg_pds_doc_version
  ON public.public_document_snapshots (doc_type, doc_source, doc_id, snapshot_version);
CREATE INDEX IF NOT EXISTS idx_pg_pds_customer
  ON public.public_document_snapshots (customer_id, created_at DESC);