CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email TEXT UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS bank_connections (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    bank_code TEXT NOT NULL,
    display_name TEXT NOT NULL,
    credential_encrypted BYTEA NOT NULL,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'invalid', 'locked')),
    last_sync_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_bank_connections_user_id
    ON bank_connections(user_id);

CREATE TABLE IF NOT EXISTS sync_runs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    bank_connection_id UUID NOT NULL REFERENCES bank_connections(id) ON DELETE CASCADE,
    status TEXT NOT NULL CHECK (status IN ('queued', 'running', 'success', 'partial_success', 'failed')),
    started_at TIMESTAMPTZ,
    finished_at TIMESTAMPTZ,
    error_summary TEXT,
    raw_result_json JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sync_runs_connection_created_at
    ON sync_runs(bank_connection_id, created_at DESC);

CREATE TABLE IF NOT EXISTS accounts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    bank_connection_id UUID NOT NULL REFERENCES bank_connections(id) ON DELETE CASCADE,
    external_account_key TEXT NOT NULL,
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK (type IN ('deposit', 'credit_card', 'loan')),
    currency TEXT NOT NULL DEFAULT 'TWD',
    credit_limit NUMERIC(18, 2),
    available_credit NUMERIC(18, 2),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (bank_connection_id, external_account_key)
);

CREATE INDEX IF NOT EXISTS idx_accounts_user_id
    ON accounts(user_id);

CREATE TABLE IF NOT EXISTS transactions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    account_id UUID NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    sync_run_id UUID NOT NULL REFERENCES sync_runs(id) ON DELETE CASCADE,
    external_txn_key TEXT NOT NULL,
    txn_date DATE NOT NULL,
    description TEXT NOT NULL,
    amount NUMERIC(18, 2) NOT NULL,
    balance NUMERIC(18, 2),
    currency TEXT NOT NULL DEFAULT 'TWD',
    raw_text TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (account_id, external_txn_key)
);

CREATE INDEX IF NOT EXISTS idx_transactions_account_date
    ON transactions(account_id, txn_date DESC);

CREATE INDEX IF NOT EXISTS idx_transactions_user_date
    ON transactions(user_id, txn_date DESC);

CREATE TABLE IF NOT EXISTS credit_card_bills (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    account_id UUID NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    sync_run_id UUID NOT NULL REFERENCES sync_runs(id) ON DELETE CASCADE,
    external_bill_key TEXT NOT NULL,
    transaction_date DATE NOT NULL,
    posting_date DATE NOT NULL,
    description TEXT NOT NULL,
    amount NUMERIC(18, 2) NOT NULL,
    currency TEXT NOT NULL DEFAULT 'TWD',
    card_last_four TEXT NOT NULL,
    raw_text TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (account_id, external_bill_key)
);

CREATE INDEX IF NOT EXISTS idx_credit_card_bills_account_dates
    ON credit_card_bills(account_id, posting_date DESC, transaction_date DESC);

CREATE TABLE IF NOT EXISTS loans (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    account_id UUID NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    sync_run_id UUID NOT NULL REFERENCES sync_runs(id) ON DELETE CASCADE,
    external_loan_key TEXT NOT NULL,
    description TEXT NOT NULL,
    amount NUMERIC(18, 2) NOT NULL,
    interest_rate NUMERIC(8, 4),
    maturity_date DATE,
    currency TEXT NOT NULL DEFAULT 'TWD',
    raw_text TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (account_id, external_loan_key)
);

CREATE INDEX IF NOT EXISTS idx_loans_account_id
    ON loans(account_id);

CREATE TABLE IF NOT EXISTS categories (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    icon TEXT NOT NULL DEFAULT 'label',
    color TEXT NOT NULL DEFAULT 'FF9E9E9E',
    direction TEXT NOT NULL CHECK (direction IN ('income', 'expense', 'transfer')),
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_categories_user_direction ON categories(user_id, direction);
CREATE UNIQUE INDEX IF NOT EXISTS idx_categories_unique_name_direction
    ON categories(user_id, name, direction);

CREATE TABLE IF NOT EXISTS category_match_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    category_id UUID NOT NULL REFERENCES categories(id) ON DELETE CASCADE,
    direction TEXT NOT NULL CHECK (direction IN ('income', 'expense', 'transfer')),
    match_type TEXT NOT NULL CHECK (match_type IN ('exact', 'similar')),
    pattern TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, direction, match_type, pattern)
);
CREATE INDEX IF NOT EXISTS idx_category_match_rules_user_direction
    ON category_match_rules(user_id, direction, match_type);

ALTER TABLE categories ADD COLUMN IF NOT EXISTS color TEXT NOT NULL DEFAULT 'FF9E9E9E';

ALTER TABLE accounts ADD COLUMN IF NOT EXISTS credit_limit NUMERIC(18, 2);
ALTER TABLE accounts ADD COLUMN IF NOT EXISTS available_credit NUMERIC(18, 2);
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS category_id UUID REFERENCES categories(id) ON DELETE SET NULL;
ALTER TABLE credit_card_bills ADD COLUMN IF NOT EXISTS category_id UUID REFERENCES categories(id) ON DELETE SET NULL;

CREATE TABLE IF NOT EXISTS bill_summaries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    bank_connection_id UUID NOT NULL REFERENCES bank_connections(id) ON DELETE CASCADE,
    bill_type TEXT NOT NULL CHECK (bill_type IN ('credit_card', 'telecom')),
    amount NUMERIC(18, 2) NOT NULL,
    min_payment NUMERIC(18, 2) NOT NULL,
    due_date DATE NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (bank_connection_id, bill_type, due_date)
);
CREATE INDEX IF NOT EXISTS idx_bill_summaries_user_due_date
    ON bill_summaries(user_id, due_date DESC);

ALTER TABLE transactions ADD COLUMN IF NOT EXISTS excluded_at TIMESTAMPTZ;
ALTER TABLE credit_card_bills ADD COLUMN IF NOT EXISTS excluded_at TIMESTAMPTZ;

ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ;
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS statement_date DATE;
ALTER TABLE bill_summaries ADD COLUMN IF NOT EXISTS account_id UUID REFERENCES accounts(id) ON DELETE CASCADE;

ALTER TABLE accounts ADD COLUMN IF NOT EXISTS balance NUMERIC(18, 2);

ALTER TABLE bank_connections ADD COLUMN IF NOT EXISTS sort_order INT NOT NULL DEFAULT 0;

ALTER TABLE transactions ALTER COLUMN sync_run_id DROP NOT NULL;
ALTER TABLE accounts ALTER COLUMN bank_connection_id DROP NOT NULL;

-- Allow 'transfer' direction in categories and match rules
ALTER TABLE categories DROP CONSTRAINT IF EXISTS categories_direction_check;
ALTER TABLE categories ADD CONSTRAINT categories_direction_check CHECK (direction IN ('income', 'expense', 'transfer'));
ALTER TABLE category_match_rules DROP CONSTRAINT IF EXISTS category_match_rules_direction_check;
ALTER TABLE category_match_rules ADD CONSTRAINT category_match_rules_direction_check CHECK (direction IN ('income', 'expense', 'transfer'));

ALTER TABLE accounts ADD COLUMN IF NOT EXISTS sort_order INT NOT NULL DEFAULT 0;
