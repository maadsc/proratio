SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: btree_gist; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA public;


--
-- Name: EXTENSION btree_gist; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION btree_gist IS 'support for indexing common datatypes in GiST';


--
-- Name: vector; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA public;


--
-- Name: EXTENSION vector; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION vector IS 'vector data type and ivfflat and hnsw access methods';


--
-- Name: check_invoice_balances(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_invoice_balances() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  lines_total bigint;
BEGIN
  IF NEW.status = 'draft' THEN
    RETURN NULL;
  END IF;
  SELECT COALESCE(SUM(amount_minor), 0) INTO lines_total FROM invoice_lines WHERE invoice_id = NEW.id;
  IF lines_total <> NEW.subtotal_minor THEN
    RAISE EXCEPTION 'invoice %: lines sum to %, subtotal is %', NEW.number, lines_total, NEW.subtotal_minor
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NULL;
END;
$$;


--
-- Name: forbid_mutation(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.forbid_mutation() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION '% is append-only: % is not allowed', TG_TABLE_NAME, TG_OP
    USING ERRCODE = 'restrict_violation';
END;
$$;


--
-- Name: guard_finalized_invoice(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_finalized_invoice() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status <> 'draft' THEN
      RAISE EXCEPTION 'invoice % is finalized and cannot be deleted', OLD.number
        USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.status <> 'draft' AND (
       NEW.customer_id, NEW.subscription_id, NEW.currency, NEW.series, NEW.fiscal_year, NEW.sequence_no,
       NEW.number, NEW.period_start, NEW.period_end, NEW.subtotal_minor, NEW.tax_rate, NEW.tax_minor,
       NEW.total_minor, NEW.issued_on, NEW.due_on, NEW.finalized_at
     ) IS DISTINCT FROM (
       OLD.customer_id, OLD.subscription_id, OLD.currency, OLD.series, OLD.fiscal_year, OLD.sequence_no,
       OLD.number, OLD.period_start, OLD.period_end, OLD.subtotal_minor, OLD.tax_rate, OLD.tax_minor,
       OLD.total_minor, OLD.issued_on, OLD.due_on, OLD.finalized_at
     ) THEN
    RAISE EXCEPTION 'invoice % is finalized: its content cannot change', OLD.number
      USING ERRCODE = 'restrict_violation';
  END IF;

  IF OLD.status <> 'draft' AND NEW.status = 'draft' THEN
    RAISE EXCEPTION 'invoice % cannot go back to draft', OLD.number USING ERRCODE = 'restrict_violation';
  END IF;
  RETURN NEW;
END;
$$;


--
-- Name: guard_invoice_lines(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_invoice_lines() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  parent_status text;
BEGIN
  SELECT status INTO parent_status FROM invoices
    WHERE id = COALESCE(NEW.invoice_id, OLD.invoice_id);
  IF parent_status IS DISTINCT FROM 'draft' THEN
    RAISE EXCEPTION 'lines of a finalized invoice cannot change' USING ERRCODE = 'restrict_violation';
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: accounting_exports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.accounting_exports (
    id bigint NOT NULL,
    month date NOT NULL,
    file_name character varying NOT NULL,
    checksum character varying NOT NULL,
    rows_count integer NOT NULL,
    uploaded_at timestamp(6) without time zone NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: accounting_exports_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.accounting_exports_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: accounting_exports_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.accounting_exports_id_seq OWNED BY public.accounting_exports.id;


--
-- Name: api_keys; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.api_keys (
    id bigint NOT NULL,
    name character varying NOT NULL,
    token_digest character varying NOT NULL,
    active boolean DEFAULT true NOT NULL,
    rate_limit_per_minute integer DEFAULT 600 NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: api_keys_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.api_keys_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: api_keys_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.api_keys_id_seq OWNED BY public.api_keys.id;


--
-- Name: ar_internal_metadata; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ar_internal_metadata (
    key character varying NOT NULL,
    value character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: bank_statements; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bank_statements (
    id bigint NOT NULL,
    account_iban character varying NOT NULL,
    statement_ref character varying NOT NULL,
    file_name character varying NOT NULL,
    checksum character varying NOT NULL,
    content_digest character varying NOT NULL,
    currency character varying(3) NOT NULL,
    opening_balance_minor bigint NOT NULL,
    closing_balance_minor bigint NOT NULL,
    booked_from date NOT NULL,
    booked_to date NOT NULL,
    entries_count integer NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: bank_statements_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.bank_statements_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: bank_statements_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.bank_statements_id_seq OWNED BY public.bank_statements.id;


--
-- Name: credit_notes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.credit_notes (
    id bigint NOT NULL,
    invoice_id bigint NOT NULL,
    series character varying DEFAULT 'CN'::character varying NOT NULL,
    fiscal_year integer NOT NULL,
    sequence_no bigint NOT NULL,
    number character varying NOT NULL,
    subtotal_minor bigint NOT NULL,
    tax_minor bigint NOT NULL,
    total_minor bigint NOT NULL,
    reason character varying NOT NULL,
    issued_on date NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT credit_notes_amounts_valid CHECK (((total_minor = (subtotal_minor + tax_minor)) AND (total_minor > 0)))
);


--
-- Name: credit_notes_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.credit_notes_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: credit_notes_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.credit_notes_id_seq OWNED BY public.credit_notes.id;


--
-- Name: customers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.customers (
    id bigint NOT NULL,
    name character varying NOT NULL,
    email character varying NOT NULL,
    external_ref character varying NOT NULL,
    currency character varying(3) NOT NULL,
    country character varying(2) NOT NULL,
    tax_rate numeric(5,4) DEFAULT 0.0 NOT NULL,
    payment_reference character varying NOT NULL,
    card_on_file boolean DEFAULT false NOT NULL,
    entitlements_version bigint DEFAULT 0 NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT customers_currency_iso CHECK (((currency)::text ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT customers_tax_rate_range CHECK (((tax_rate >= (0)::numeric) AND (tax_rate < (1)::numeric)))
);


--
-- Name: customers_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.customers_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: customers_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.customers_id_seq OWNED BY public.customers.id;


--
-- Name: document_number_series; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_number_series (
    id bigint NOT NULL,
    series character varying NOT NULL,
    fiscal_year integer NOT NULL,
    next_value bigint DEFAULT 1 NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT document_number_series_positive CHECK ((next_value >= 1))
);


--
-- Name: document_number_series_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.document_number_series_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: document_number_series_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.document_number_series_id_seq OWNED BY public.document_number_series.id;


--
-- Name: idempotency_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.idempotency_records (
    id bigint NOT NULL,
    api_key_id bigint NOT NULL,
    key character varying NOT NULL,
    request_method character varying NOT NULL,
    request_path character varying NOT NULL,
    fingerprint character varying NOT NULL,
    response_status integer,
    response_content_type character varying,
    response_body text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: idempotency_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.idempotency_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: idempotency_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.idempotency_records_id_seq OWNED BY public.idempotency_records.id;


--
-- Name: inbound_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.inbound_events (
    id bigint NOT NULL,
    provider character varying NOT NULL,
    external_id character varying NOT NULL,
    event_type character varying NOT NULL,
    payload jsonb NOT NULL,
    status character varying DEFAULT 'received'::character varying NOT NULL,
    error text,
    processed_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: inbound_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.inbound_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: inbound_events_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.inbound_events_id_seq OWNED BY public.inbound_events.id;


--
-- Name: invoice_lines; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.invoice_lines (
    id bigint NOT NULL,
    invoice_id bigint NOT NULL,
    "position" integer NOT NULL,
    kind character varying NOT NULL,
    description character varying NOT NULL,
    quantity numeric(20,6) DEFAULT 1.0 NOT NULL,
    unit_amount numeric(24,10),
    amount_minor bigint NOT NULL,
    feature_key character varying,
    period_start date,
    period_end date,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT invoice_lines_kind_valid CHECK (((kind)::text = ANY (ARRAY[('subscription'::character varying)::text, ('usage'::character varying)::text, ('usage_rerate'::character varying)::text, ('proration_credit'::character varying)::text, ('proration_charge'::character varying)::text, ('credit_carried_forward'::character varying)::text, ('adjustment'::character varying)::text])))
);


--
-- Name: invoice_lines_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.invoice_lines_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: invoice_lines_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.invoice_lines_id_seq OWNED BY public.invoice_lines.id;


--
-- Name: invoices; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.invoices (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    subscription_id bigint,
    currency character varying(3) NOT NULL,
    status character varying DEFAULT 'draft'::character varying NOT NULL,
    series character varying DEFAULT 'INV'::character varying NOT NULL,
    fiscal_year integer,
    sequence_no bigint,
    number character varying,
    period_start date,
    period_end date,
    subtotal_minor bigint DEFAULT 0 NOT NULL,
    tax_rate numeric(5,4) DEFAULT 0.0 NOT NULL,
    tax_minor bigint DEFAULT 0 NOT NULL,
    total_minor bigint DEFAULT 0 NOT NULL,
    amount_paid_minor bigint DEFAULT 0 NOT NULL,
    amount_credited_minor bigint DEFAULT 0 NOT NULL,
    issued_on date,
    due_on date,
    billing_key character varying,
    finalized_at timestamp(6) without time zone,
    paid_at timestamp(6) without time zone,
    voided_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT invoices_amounts_non_negative CHECK (((total_minor >= 0) AND (tax_minor >= 0))),
    CONSTRAINT invoices_numbered_iff_final CHECK ((((status)::text = 'draft'::text) = (number IS NULL))),
    CONSTRAINT invoices_paid_means_settled CHECK ((((status)::text <> 'paid'::text) OR ((amount_paid_minor + amount_credited_minor) = total_minor))),
    CONSTRAINT invoices_settlement_bounded CHECK (((amount_paid_minor >= 0) AND (amount_credited_minor >= 0) AND ((amount_paid_minor + amount_credited_minor) <= total_minor))),
    CONSTRAINT invoices_status_valid CHECK (((status)::text = ANY (ARRAY[('draft'::character varying)::text, ('open'::character varying)::text, ('paid'::character varying)::text, ('void'::character varying)::text, ('uncollectible'::character varying)::text]))),
    CONSTRAINT invoices_total_consistent CHECK ((total_minor = (subtotal_minor + tax_minor)))
);


--
-- Name: invoices_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.invoices_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: invoices_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.invoices_id_seq OWNED BY public.invoices.id;


--
-- Name: match_suggestions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.match_suggestions (
    id bigint NOT NULL,
    payment_id bigint NOT NULL,
    status character varying DEFAULT 'pending'::character varying NOT NULL,
    model character varying NOT NULL,
    prompt_version character varying NOT NULL,
    candidates jsonb DEFAULT '[]'::jsonb NOT NULL,
    suggestion jsonb,
    validation_errors jsonb DEFAULT '[]'::jsonb NOT NULL,
    input_tokens integer DEFAULT 0 NOT NULL,
    output_tokens integer DEFAULT 0 NOT NULL,
    duration_ms integer,
    error text,
    decided_by character varying,
    decided_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT match_suggestions_status_valid CHECK (((status)::text = ANY (ARRAY[('pending'::character varying)::text, ('proposed'::character varying)::text, ('no_match'::character varying)::text, ('invalid'::character varying)::text, ('refused'::character varying)::text, ('failed'::character varying)::text, ('accepted'::character varying)::text, ('rejected'::character varying)::text])))
);


--
-- Name: match_suggestions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.match_suggestions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: match_suggestions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.match_suggestions_id_seq OWNED BY public.match_suggestions.id;


--
-- Name: metered_components; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.metered_components (
    id bigint NOT NULL,
    plan_id bigint NOT NULL,
    feature_key character varying NOT NULL,
    unit_label character varying NOT NULL,
    pricing_model character varying NOT NULL,
    tiers jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT metered_components_model_valid CHECK (((pricing_model)::text = ANY (ARRAY[('graduated'::character varying)::text, ('volume'::character varying)::text]))),
    CONSTRAINT metered_components_tiers_present CHECK (((jsonb_typeof(tiers) = 'array'::text) AND (jsonb_array_length(tiers) > 0)))
);


--
-- Name: metered_components_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.metered_components_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: metered_components_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.metered_components_id_seq OWNED BY public.metered_components.id;


--
-- Name: outbox_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.outbox_events (
    id bigint NOT NULL,
    event_type character varying NOT NULL,
    aggregate_type character varying NOT NULL,
    aggregate_id bigint NOT NULL,
    payload jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    dispatched_at timestamp(6) without time zone
);


--
-- Name: outbox_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.outbox_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: outbox_events_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.outbox_events_id_seq OWNED BY public.outbox_events.id;


--
-- Name: payer_aliases; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.payer_aliases (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    alias character varying NOT NULL,
    normalized character varying NOT NULL,
    source character varying NOT NULL,
    embedding public.vector(256) NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: payer_aliases_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.payer_aliases_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payer_aliases_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.payer_aliases_id_seq OWNED BY public.payer_aliases.id;


--
-- Name: payment_allocations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.payment_allocations (
    id bigint NOT NULL,
    payment_id bigint NOT NULL,
    invoice_id bigint NOT NULL,
    amount_minor bigint NOT NULL,
    method character varying NOT NULL,
    allocated_by character varying NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT payment_allocations_method_valid CHECK (((method)::text = ANY (ARRAY[('card'::character varying)::text, ('reference'::character varying)::text, ('exact_amount'::character varying)::text, ('combination'::character varying)::text, ('oldest_first'::character varying)::text, ('manual'::character varying)::text, ('ai_assisted'::character varying)::text]))),
    CONSTRAINT payment_allocations_positive CHECK ((amount_minor > 0))
);


--
-- Name: payment_allocations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.payment_allocations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payment_allocations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.payment_allocations_id_seq OWNED BY public.payment_allocations.id;


--
-- Name: payment_attempts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.payment_attempts (
    id bigint NOT NULL,
    invoice_id bigint NOT NULL,
    attempt_no integer NOT NULL,
    scheduled_for timestamp(6) without time zone NOT NULL,
    status character varying DEFAULT 'scheduled'::character varying NOT NULL,
    provider_ref character varying,
    failure_code character varying,
    attempted_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT payment_attempts_status_valid CHECK (((status)::text = ANY (ARRAY[('scheduled'::character varying)::text, ('succeeded'::character varying)::text, ('failed'::character varying)::text, ('skipped'::character varying)::text])))
);


--
-- Name: payment_attempts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.payment_attempts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payment_attempts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.payment_attempts_id_seq OWNED BY public.payment_attempts.id;


--
-- Name: payments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.payments (
    id bigint NOT NULL,
    customer_id bigint,
    bank_statement_id bigint,
    source character varying NOT NULL,
    provider_ref character varying NOT NULL,
    currency character varying(3) NOT NULL,
    amount_minor bigint NOT NULL,
    received_on date NOT NULL,
    payer_name character varying,
    payer_iban character varying,
    remittance_info character varying,
    amount_allocated_minor bigint DEFAULT 0 NOT NULL,
    match_status character varying DEFAULT 'unmatched'::character varying NOT NULL,
    matched_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT payments_allocation_bounded CHECK (((amount_allocated_minor >= 0) AND (amount_allocated_minor <= amount_minor))),
    CONSTRAINT payments_amount_positive CHECK ((amount_minor > 0)),
    CONSTRAINT payments_match_status_valid CHECK (((match_status)::text = ANY (ARRAY[('unmatched'::character varying)::text, ('matched'::character varying)::text, ('partially_matched'::character varying)::text, ('suspense'::character varying)::text]))),
    CONSTRAINT payments_matched_means_allocated CHECK ((((match_status)::text = 'matched'::text) = (amount_allocated_minor = amount_minor))),
    CONSTRAINT payments_source_valid CHECK (((source)::text = ANY (ARRAY[('card'::character varying)::text, ('bank_transfer'::character varying)::text])))
);


--
-- Name: payments_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.payments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payments_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.payments_id_seq OWNED BY public.payments.id;


--
-- Name: pending_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pending_items (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    subscription_id bigint,
    kind character varying NOT NULL,
    description character varying NOT NULL,
    amount_minor bigint NOT NULL,
    currency character varying(3) NOT NULL,
    period_start date,
    period_end date,
    invoice_id bigint,
    source_key character varying NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT pending_items_amount_non_zero CHECK ((amount_minor <> 0)),
    CONSTRAINT pending_items_kind_valid CHECK (((kind)::text = ANY (ARRAY[('proration_credit'::character varying)::text, ('proration_charge'::character varying)::text, ('credit_carried_forward'::character varying)::text, ('adjustment'::character varying)::text])))
);


--
-- Name: pending_items_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.pending_items_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: pending_items_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.pending_items_id_seq OWNED BY public.pending_items.id;


--
-- Name: plans; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.plans (
    id bigint NOT NULL,
    code character varying NOT NULL,
    name character varying NOT NULL,
    currency character varying(3) NOT NULL,
    "interval" character varying NOT NULL,
    unit_amount_minor bigint NOT NULL,
    features jsonb DEFAULT '{}'::jsonb NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT plans_amount_non_negative CHECK ((unit_amount_minor >= 0)),
    CONSTRAINT plans_currency_iso CHECK (((currency)::text ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT plans_interval_valid CHECK ((("interval")::text = ANY (ARRAY[('month'::character varying)::text, ('year'::character varying)::text])))
);


--
-- Name: plans_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.plans_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: plans_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.plans_id_seq OWNED BY public.plans.id;


--
-- Name: revenue_entries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.revenue_entries (
    id bigint NOT NULL,
    invoice_line_id bigint NOT NULL,
    invoice_id bigint NOT NULL,
    credit_note_id bigint,
    month date NOT NULL,
    currency character varying(3) NOT NULL,
    amount_minor bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: revenue_entries_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.revenue_entries_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: revenue_entries_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.revenue_entries_id_seq OWNED BY public.revenue_entries.id;


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    version character varying NOT NULL
);


--
-- Name: subscription_changes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.subscription_changes (
    id bigint NOT NULL,
    subscription_id bigint NOT NULL,
    kind character varying NOT NULL,
    from_plan_id bigint,
    to_plan_id bigint,
    from_quantity integer,
    to_quantity integer,
    effective_on date NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT subscription_changes_kind_valid CHECK (((kind)::text = ANY (ARRAY[('plan_change'::character varying)::text, ('quantity_change'::character varying)::text, ('cancel'::character varying)::text, ('reactivate'::character varying)::text])))
);


--
-- Name: subscription_changes_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.subscription_changes_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: subscription_changes_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.subscription_changes_id_seq OWNED BY public.subscription_changes.id;


--
-- Name: subscriptions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.subscriptions (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    plan_id bigint NOT NULL,
    quantity integer DEFAULT 1 NOT NULL,
    status character varying DEFAULT 'active'::character varying NOT NULL,
    billing_anchor_day integer NOT NULL,
    started_on date NOT NULL,
    current_period_start date NOT NULL,
    current_period_end date NOT NULL,
    cancel_at_period_end boolean DEFAULT false NOT NULL,
    canceled_at timestamp(6) without time zone,
    lock_version integer DEFAULT 0 NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT subscriptions_anchor_valid CHECK (((billing_anchor_day >= 1) AND (billing_anchor_day <= 31))),
    CONSTRAINT subscriptions_period_valid CHECK ((current_period_end > current_period_start)),
    CONSTRAINT subscriptions_quantity_positive CHECK ((quantity > 0)),
    CONSTRAINT subscriptions_status_valid CHECK (((status)::text = ANY (ARRAY[('active'::character varying)::text, ('past_due'::character varying)::text, ('canceled'::character varying)::text])))
);


--
-- Name: subscriptions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.subscriptions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: subscriptions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.subscriptions_id_seq OWNED BY public.subscriptions.id;


--
-- Name: usage_charges; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_charges (
    id bigint NOT NULL,
    subscription_id bigint NOT NULL,
    feature_key character varying NOT NULL,
    period_start date NOT NULL,
    period_end date NOT NULL,
    kind character varying NOT NULL,
    quantity bigint NOT NULL,
    amount_minor bigint NOT NULL,
    invoice_id bigint,
    rated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT usage_charges_kind_valid CHECK (((kind)::text = ANY (ARRAY[('period'::character varying)::text, ('rerate'::character varying)::text])))
);


--
-- Name: usage_charges_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.usage_charges_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: usage_charges_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.usage_charges_id_seq OWNED BY public.usage_charges.id;


--
-- Name: usage_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
)
PARTITION BY RANGE (occurred_at);


--
-- Name: usage_events_2026_01; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_01 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_02; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_02 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_03; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_03 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_04; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_04 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_05; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_05 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_06; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_06 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_07; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_07 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_08; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_08 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_09; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_09 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_10; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_10 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_11; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_11 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2026_12; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2026_12 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_01; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_01 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_02; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_02 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_03; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_03 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_04; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_04 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_05; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_05 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_06; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_06 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_07; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_07 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_08; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_08 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_09; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_09 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_10; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_10 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_11; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_11 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_2027_12; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_2027_12 (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_default; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_events_default (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key text NOT NULL,
    quantity bigint NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    idempotency_key text NOT NULL,
    received_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT usage_events_quantity_check CHECK ((quantity > 0))
);


--
-- Name: usage_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.usage_events ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.usage_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: usage_rollups; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.usage_rollups (
    id bigint NOT NULL,
    customer_id bigint NOT NULL,
    feature_key character varying NOT NULL,
    hour timestamp(6) without time zone NOT NULL,
    quantity bigint NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: usage_rollups_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.usage_rollups_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: usage_rollups_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.usage_rollups_id_seq OWNED BY public.usage_rollups.id;


--
-- Name: webhook_deliveries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.webhook_deliveries (
    id bigint NOT NULL,
    outbox_event_id bigint NOT NULL,
    webhook_endpoint_id bigint NOT NULL,
    status character varying DEFAULT 'pending'::character varying NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    last_response_status integer,
    last_error text,
    delivered_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT webhook_deliveries_status_valid CHECK (((status)::text = ANY (ARRAY[('pending'::character varying)::text, ('delivered'::character varying)::text, ('dead'::character varying)::text])))
);


--
-- Name: webhook_deliveries_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.webhook_deliveries_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: webhook_deliveries_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.webhook_deliveries_id_seq OWNED BY public.webhook_deliveries.id;


--
-- Name: webhook_endpoints; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.webhook_endpoints (
    id bigint NOT NULL,
    url character varying NOT NULL,
    secret character varying NOT NULL,
    previous_secret character varying,
    previous_secret_expires_at timestamp(6) without time zone,
    event_types character varying[] DEFAULT '{}'::character varying[] NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: webhook_endpoints_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.webhook_endpoints_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: webhook_endpoints_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.webhook_endpoints_id_seq OWNED BY public.webhook_endpoints.id;


--
-- Name: usage_events_2026_01; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_01 FOR VALUES FROM ('2026-01-01 00:00:00+00') TO ('2026-02-01 00:00:00+00');


--
-- Name: usage_events_2026_02; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_02 FOR VALUES FROM ('2026-02-01 00:00:00+00') TO ('2026-03-01 00:00:00+00');


--
-- Name: usage_events_2026_03; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_03 FOR VALUES FROM ('2026-03-01 00:00:00+00') TO ('2026-04-01 00:00:00+00');


--
-- Name: usage_events_2026_04; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_04 FOR VALUES FROM ('2026-04-01 00:00:00+00') TO ('2026-05-01 00:00:00+00');


--
-- Name: usage_events_2026_05; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_05 FOR VALUES FROM ('2026-05-01 00:00:00+00') TO ('2026-06-01 00:00:00+00');


--
-- Name: usage_events_2026_06; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_06 FOR VALUES FROM ('2026-06-01 00:00:00+00') TO ('2026-07-01 00:00:00+00');


--
-- Name: usage_events_2026_07; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_07 FOR VALUES FROM ('2026-07-01 00:00:00+00') TO ('2026-08-01 00:00:00+00');


--
-- Name: usage_events_2026_08; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_08 FOR VALUES FROM ('2026-08-01 00:00:00+00') TO ('2026-09-01 00:00:00+00');


--
-- Name: usage_events_2026_09; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_09 FOR VALUES FROM ('2026-09-01 00:00:00+00') TO ('2026-10-01 00:00:00+00');


--
-- Name: usage_events_2026_10; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_10 FOR VALUES FROM ('2026-10-01 00:00:00+00') TO ('2026-11-01 00:00:00+00');


--
-- Name: usage_events_2026_11; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_11 FOR VALUES FROM ('2026-11-01 00:00:00+00') TO ('2026-12-01 00:00:00+00');


--
-- Name: usage_events_2026_12; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2026_12 FOR VALUES FROM ('2026-12-01 00:00:00+00') TO ('2027-01-01 00:00:00+00');


--
-- Name: usage_events_2027_01; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_01 FOR VALUES FROM ('2027-01-01 00:00:00+00') TO ('2027-02-01 00:00:00+00');


--
-- Name: usage_events_2027_02; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_02 FOR VALUES FROM ('2027-02-01 00:00:00+00') TO ('2027-03-01 00:00:00+00');


--
-- Name: usage_events_2027_03; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_03 FOR VALUES FROM ('2027-03-01 00:00:00+00') TO ('2027-04-01 00:00:00+00');


--
-- Name: usage_events_2027_04; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_04 FOR VALUES FROM ('2027-04-01 00:00:00+00') TO ('2027-05-01 00:00:00+00');


--
-- Name: usage_events_2027_05; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_05 FOR VALUES FROM ('2027-05-01 00:00:00+00') TO ('2027-06-01 00:00:00+00');


--
-- Name: usage_events_2027_06; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_06 FOR VALUES FROM ('2027-06-01 00:00:00+00') TO ('2027-07-01 00:00:00+00');


--
-- Name: usage_events_2027_07; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_07 FOR VALUES FROM ('2027-07-01 00:00:00+00') TO ('2027-08-01 00:00:00+00');


--
-- Name: usage_events_2027_08; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_08 FOR VALUES FROM ('2027-08-01 00:00:00+00') TO ('2027-09-01 00:00:00+00');


--
-- Name: usage_events_2027_09; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_09 FOR VALUES FROM ('2027-09-01 00:00:00+00') TO ('2027-10-01 00:00:00+00');


--
-- Name: usage_events_2027_10; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_10 FOR VALUES FROM ('2027-10-01 00:00:00+00') TO ('2027-11-01 00:00:00+00');


--
-- Name: usage_events_2027_11; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_11 FOR VALUES FROM ('2027-11-01 00:00:00+00') TO ('2027-12-01 00:00:00+00');


--
-- Name: usage_events_2027_12; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_2027_12 FOR VALUES FROM ('2027-12-01 00:00:00+00') TO ('2028-01-01 00:00:00+00');


--
-- Name: usage_events_default; Type: TABLE ATTACH; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events ATTACH PARTITION public.usage_events_default DEFAULT;


--
-- Name: accounting_exports id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.accounting_exports ALTER COLUMN id SET DEFAULT nextval('public.accounting_exports_id_seq'::regclass);


--
-- Name: api_keys id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.api_keys ALTER COLUMN id SET DEFAULT nextval('public.api_keys_id_seq'::regclass);


--
-- Name: bank_statements id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bank_statements ALTER COLUMN id SET DEFAULT nextval('public.bank_statements_id_seq'::regclass);


--
-- Name: credit_notes id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.credit_notes ALTER COLUMN id SET DEFAULT nextval('public.credit_notes_id_seq'::regclass);


--
-- Name: customers id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customers ALTER COLUMN id SET DEFAULT nextval('public.customers_id_seq'::regclass);


--
-- Name: document_number_series id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_number_series ALTER COLUMN id SET DEFAULT nextval('public.document_number_series_id_seq'::regclass);


--
-- Name: idempotency_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.idempotency_records ALTER COLUMN id SET DEFAULT nextval('public.idempotency_records_id_seq'::regclass);


--
-- Name: inbound_events id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.inbound_events ALTER COLUMN id SET DEFAULT nextval('public.inbound_events_id_seq'::regclass);


--
-- Name: invoice_lines id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice_lines ALTER COLUMN id SET DEFAULT nextval('public.invoice_lines_id_seq'::regclass);


--
-- Name: invoices id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoices ALTER COLUMN id SET DEFAULT nextval('public.invoices_id_seq'::regclass);


--
-- Name: match_suggestions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_suggestions ALTER COLUMN id SET DEFAULT nextval('public.match_suggestions_id_seq'::regclass);


--
-- Name: metered_components id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.metered_components ALTER COLUMN id SET DEFAULT nextval('public.metered_components_id_seq'::regclass);


--
-- Name: outbox_events id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.outbox_events ALTER COLUMN id SET DEFAULT nextval('public.outbox_events_id_seq'::regclass);


--
-- Name: payer_aliases id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payer_aliases ALTER COLUMN id SET DEFAULT nextval('public.payer_aliases_id_seq'::regclass);


--
-- Name: payment_allocations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_allocations ALTER COLUMN id SET DEFAULT nextval('public.payment_allocations_id_seq'::regclass);


--
-- Name: payment_attempts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_attempts ALTER COLUMN id SET DEFAULT nextval('public.payment_attempts_id_seq'::regclass);


--
-- Name: payments id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments ALTER COLUMN id SET DEFAULT nextval('public.payments_id_seq'::regclass);


--
-- Name: pending_items id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pending_items ALTER COLUMN id SET DEFAULT nextval('public.pending_items_id_seq'::regclass);


--
-- Name: plans id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.plans ALTER COLUMN id SET DEFAULT nextval('public.plans_id_seq'::regclass);


--
-- Name: revenue_entries id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.revenue_entries ALTER COLUMN id SET DEFAULT nextval('public.revenue_entries_id_seq'::regclass);


--
-- Name: subscription_changes id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription_changes ALTER COLUMN id SET DEFAULT nextval('public.subscription_changes_id_seq'::regclass);


--
-- Name: subscriptions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriptions ALTER COLUMN id SET DEFAULT nextval('public.subscriptions_id_seq'::regclass);


--
-- Name: usage_charges id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_charges ALTER COLUMN id SET DEFAULT nextval('public.usage_charges_id_seq'::regclass);


--
-- Name: usage_rollups id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_rollups ALTER COLUMN id SET DEFAULT nextval('public.usage_rollups_id_seq'::regclass);


--
-- Name: webhook_deliveries id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.webhook_deliveries ALTER COLUMN id SET DEFAULT nextval('public.webhook_deliveries_id_seq'::regclass);


--
-- Name: webhook_endpoints id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.webhook_endpoints ALTER COLUMN id SET DEFAULT nextval('public.webhook_endpoints_id_seq'::regclass);


--
-- Name: accounting_exports accounting_exports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.accounting_exports
    ADD CONSTRAINT accounting_exports_pkey PRIMARY KEY (id);


--
-- Name: api_keys api_keys_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.api_keys
    ADD CONSTRAINT api_keys_pkey PRIMARY KEY (id);


--
-- Name: ar_internal_metadata ar_internal_metadata_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ar_internal_metadata
    ADD CONSTRAINT ar_internal_metadata_pkey PRIMARY KEY (key);


--
-- Name: bank_statements bank_statements_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bank_statements
    ADD CONSTRAINT bank_statements_pkey PRIMARY KEY (id);


--
-- Name: credit_notes credit_notes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.credit_notes
    ADD CONSTRAINT credit_notes_pkey PRIMARY KEY (id);


--
-- Name: customers customers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customers
    ADD CONSTRAINT customers_pkey PRIMARY KEY (id);


--
-- Name: document_number_series document_number_series_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_number_series
    ADD CONSTRAINT document_number_series_pkey PRIMARY KEY (id);


--
-- Name: idempotency_records idempotency_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.idempotency_records
    ADD CONSTRAINT idempotency_records_pkey PRIMARY KEY (id);


--
-- Name: inbound_events inbound_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.inbound_events
    ADD CONSTRAINT inbound_events_pkey PRIMARY KEY (id);


--
-- Name: invoice_lines invoice_lines_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice_lines
    ADD CONSTRAINT invoice_lines_pkey PRIMARY KEY (id);


--
-- Name: invoices invoices_no_double_billing; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoices
    ADD CONSTRAINT invoices_no_double_billing EXCLUDE USING gist (subscription_id WITH =, daterange(period_start, period_end) WITH &&) WHERE (((subscription_id IS NOT NULL) AND (period_start IS NOT NULL) AND ((status)::text <> 'void'::text)));


--
-- Name: invoices invoices_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoices
    ADD CONSTRAINT invoices_pkey PRIMARY KEY (id);


--
-- Name: match_suggestions match_suggestions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_suggestions
    ADD CONSTRAINT match_suggestions_pkey PRIMARY KEY (id);


--
-- Name: metered_components metered_components_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.metered_components
    ADD CONSTRAINT metered_components_pkey PRIMARY KEY (id);


--
-- Name: outbox_events outbox_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.outbox_events
    ADD CONSTRAINT outbox_events_pkey PRIMARY KEY (id);


--
-- Name: payer_aliases payer_aliases_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payer_aliases
    ADD CONSTRAINT payer_aliases_pkey PRIMARY KEY (id);


--
-- Name: payment_allocations payment_allocations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_allocations
    ADD CONSTRAINT payment_allocations_pkey PRIMARY KEY (id);


--
-- Name: payment_attempts payment_attempts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_attempts
    ADD CONSTRAINT payment_attempts_pkey PRIMARY KEY (id);


--
-- Name: payments payments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (id);


--
-- Name: pending_items pending_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pending_items
    ADD CONSTRAINT pending_items_pkey PRIMARY KEY (id);


--
-- Name: plans plans_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.plans
    ADD CONSTRAINT plans_pkey PRIMARY KEY (id);


--
-- Name: revenue_entries revenue_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.revenue_entries
    ADD CONSTRAINT revenue_entries_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: subscription_changes subscription_changes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription_changes
    ADD CONSTRAINT subscription_changes_pkey PRIMARY KEY (id);


--
-- Name: subscriptions subscriptions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriptions
    ADD CONSTRAINT subscriptions_pkey PRIMARY KEY (id);


--
-- Name: usage_charges usage_charges_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_charges
    ADD CONSTRAINT usage_charges_pkey PRIMARY KEY (id);


--
-- Name: usage_events usage_events_idempotent; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events
    ADD CONSTRAINT usage_events_idempotent UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_01 usage_events_2026_01_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_01
    ADD CONSTRAINT usage_events_2026_01_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events usage_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events
    ADD CONSTRAINT usage_events_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_01 usage_events_2026_01_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_01
    ADD CONSTRAINT usage_events_2026_01_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_02 usage_events_2026_02_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_02
    ADD CONSTRAINT usage_events_2026_02_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_02 usage_events_2026_02_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_02
    ADD CONSTRAINT usage_events_2026_02_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_03 usage_events_2026_03_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_03
    ADD CONSTRAINT usage_events_2026_03_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_03 usage_events_2026_03_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_03
    ADD CONSTRAINT usage_events_2026_03_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_04 usage_events_2026_04_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_04
    ADD CONSTRAINT usage_events_2026_04_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_04 usage_events_2026_04_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_04
    ADD CONSTRAINT usage_events_2026_04_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_05 usage_events_2026_05_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_05
    ADD CONSTRAINT usage_events_2026_05_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_05 usage_events_2026_05_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_05
    ADD CONSTRAINT usage_events_2026_05_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_06 usage_events_2026_06_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_06
    ADD CONSTRAINT usage_events_2026_06_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_06 usage_events_2026_06_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_06
    ADD CONSTRAINT usage_events_2026_06_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_07 usage_events_2026_07_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_07
    ADD CONSTRAINT usage_events_2026_07_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_07 usage_events_2026_07_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_07
    ADD CONSTRAINT usage_events_2026_07_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_08 usage_events_2026_08_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_08
    ADD CONSTRAINT usage_events_2026_08_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_08 usage_events_2026_08_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_08
    ADD CONSTRAINT usage_events_2026_08_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_09 usage_events_2026_09_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_09
    ADD CONSTRAINT usage_events_2026_09_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_09 usage_events_2026_09_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_09
    ADD CONSTRAINT usage_events_2026_09_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_10 usage_events_2026_10_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_10
    ADD CONSTRAINT usage_events_2026_10_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_10 usage_events_2026_10_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_10
    ADD CONSTRAINT usage_events_2026_10_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_11 usage_events_2026_11_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_11
    ADD CONSTRAINT usage_events_2026_11_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_11 usage_events_2026_11_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_11
    ADD CONSTRAINT usage_events_2026_11_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2026_12 usage_events_2026_12_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_12
    ADD CONSTRAINT usage_events_2026_12_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2026_12 usage_events_2026_12_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2026_12
    ADD CONSTRAINT usage_events_2026_12_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_01 usage_events_2027_01_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_01
    ADD CONSTRAINT usage_events_2027_01_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_01 usage_events_2027_01_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_01
    ADD CONSTRAINT usage_events_2027_01_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_02 usage_events_2027_02_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_02
    ADD CONSTRAINT usage_events_2027_02_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_02 usage_events_2027_02_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_02
    ADD CONSTRAINT usage_events_2027_02_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_03 usage_events_2027_03_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_03
    ADD CONSTRAINT usage_events_2027_03_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_03 usage_events_2027_03_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_03
    ADD CONSTRAINT usage_events_2027_03_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_04 usage_events_2027_04_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_04
    ADD CONSTRAINT usage_events_2027_04_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_04 usage_events_2027_04_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_04
    ADD CONSTRAINT usage_events_2027_04_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_05 usage_events_2027_05_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_05
    ADD CONSTRAINT usage_events_2027_05_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_05 usage_events_2027_05_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_05
    ADD CONSTRAINT usage_events_2027_05_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_06 usage_events_2027_06_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_06
    ADD CONSTRAINT usage_events_2027_06_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_06 usage_events_2027_06_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_06
    ADD CONSTRAINT usage_events_2027_06_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_07 usage_events_2027_07_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_07
    ADD CONSTRAINT usage_events_2027_07_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_07 usage_events_2027_07_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_07
    ADD CONSTRAINT usage_events_2027_07_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_08 usage_events_2027_08_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_08
    ADD CONSTRAINT usage_events_2027_08_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_08 usage_events_2027_08_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_08
    ADD CONSTRAINT usage_events_2027_08_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_09 usage_events_2027_09_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_09
    ADD CONSTRAINT usage_events_2027_09_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_09 usage_events_2027_09_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_09
    ADD CONSTRAINT usage_events_2027_09_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_10 usage_events_2027_10_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_10
    ADD CONSTRAINT usage_events_2027_10_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_10 usage_events_2027_10_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_10
    ADD CONSTRAINT usage_events_2027_10_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_11 usage_events_2027_11_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_11
    ADD CONSTRAINT usage_events_2027_11_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_11 usage_events_2027_11_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_11
    ADD CONSTRAINT usage_events_2027_11_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_2027_12 usage_events_2027_12_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_12
    ADD CONSTRAINT usage_events_2027_12_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_2027_12 usage_events_2027_12_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_2027_12
    ADD CONSTRAINT usage_events_2027_12_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_events_default usage_events_default_customer_id_idempotency_key_occurred_a_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_default
    ADD CONSTRAINT usage_events_default_customer_id_idempotency_key_occurred_a_key UNIQUE (customer_id, idempotency_key, occurred_at);


--
-- Name: usage_events_default usage_events_default_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_events_default
    ADD CONSTRAINT usage_events_default_pkey PRIMARY KEY (id, occurred_at);


--
-- Name: usage_rollups usage_rollups_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_rollups
    ADD CONSTRAINT usage_rollups_pkey PRIMARY KEY (id);


--
-- Name: webhook_deliveries webhook_deliveries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.webhook_deliveries
    ADD CONSTRAINT webhook_deliveries_pkey PRIMARY KEY (id);


--
-- Name: webhook_endpoints webhook_endpoints_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.webhook_endpoints
    ADD CONSTRAINT webhook_endpoints_pkey PRIMARY KEY (id);


--
-- Name: idx_on_outbox_event_id_webhook_endpoint_id_7dfbd5cf02; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_outbox_event_id_webhook_endpoint_id_7dfbd5cf02 ON public.webhook_deliveries USING btree (outbox_event_id, webhook_endpoint_id);


--
-- Name: idx_on_subscription_id_feature_key_period_start_b9c6baecb1; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_on_subscription_id_feature_key_period_start_b9c6baecb1 ON public.usage_charges USING btree (subscription_id, feature_key, period_start);


--
-- Name: index_accounting_exports_on_month; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_accounting_exports_on_month ON public.accounting_exports USING btree (month);


--
-- Name: index_api_keys_on_token_digest; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_api_keys_on_token_digest ON public.api_keys USING btree (token_digest);


--
-- Name: index_bank_statements_on_account_iban_and_statement_ref; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_bank_statements_on_account_iban_and_statement_ref ON public.bank_statements USING btree (account_iban, statement_ref);


--
-- Name: index_bank_statements_on_checksum; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_bank_statements_on_checksum ON public.bank_statements USING btree (checksum);


--
-- Name: index_credit_notes_on_invoice_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_credit_notes_on_invoice_id ON public.credit_notes USING btree (invoice_id);


--
-- Name: index_credit_notes_on_number; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_credit_notes_on_number ON public.credit_notes USING btree (number);


--
-- Name: index_credit_notes_on_series_and_fiscal_year_and_sequence_no; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_credit_notes_on_series_and_fiscal_year_and_sequence_no ON public.credit_notes USING btree (series, fiscal_year, sequence_no);


--
-- Name: index_customers_on_external_ref; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_customers_on_external_ref ON public.customers USING btree (external_ref);


--
-- Name: index_customers_on_payment_reference; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_customers_on_payment_reference ON public.customers USING btree (payment_reference);


--
-- Name: index_document_number_series_on_series_and_fiscal_year; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_document_number_series_on_series_and_fiscal_year ON public.document_number_series USING btree (series, fiscal_year);


--
-- Name: index_idempotency_records_on_api_key_id_and_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_idempotency_records_on_api_key_id_and_key ON public.idempotency_records USING btree (api_key_id, key);


--
-- Name: index_idempotency_records_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_idempotency_records_on_created_at ON public.idempotency_records USING btree (created_at);


--
-- Name: index_inbound_events_on_provider_and_external_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_inbound_events_on_provider_and_external_id ON public.inbound_events USING btree (provider, external_id);


--
-- Name: index_inbound_events_on_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_inbound_events_on_status ON public.inbound_events USING btree (status) WHERE ((status)::text <> 'processed'::text);


--
-- Name: index_invoice_lines_on_invoice_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_invoice_lines_on_invoice_id ON public.invoice_lines USING btree (invoice_id);


--
-- Name: index_invoices_on_billing_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_invoices_on_billing_key ON public.invoices USING btree (billing_key);


--
-- Name: index_invoices_on_customer_id_and_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_invoices_on_customer_id_and_status ON public.invoices USING btree (customer_id, status);


--
-- Name: index_invoices_on_number; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_invoices_on_number ON public.invoices USING btree (number);


--
-- Name: index_invoices_on_series_and_fiscal_year_and_sequence_no; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_invoices_on_series_and_fiscal_year_and_sequence_no ON public.invoices USING btree (series, fiscal_year, sequence_no);


--
-- Name: index_invoices_open; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_invoices_open ON public.invoices USING btree (customer_id, due_on) WHERE ((status)::text = 'open'::text);


--
-- Name: index_match_suggestions_on_payment_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_match_suggestions_on_payment_id ON public.match_suggestions USING btree (payment_id);


--
-- Name: index_metered_components_on_plan_id_and_feature_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_metered_components_on_plan_id_and_feature_key ON public.metered_components USING btree (plan_id, feature_key);


--
-- Name: index_outbox_events_pending; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_outbox_events_pending ON public.outbox_events USING btree (id) WHERE (dispatched_at IS NULL);


--
-- Name: index_payer_aliases_on_customer_id_and_normalized; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_payer_aliases_on_customer_id_and_normalized ON public.payer_aliases USING btree (customer_id, normalized);


--
-- Name: index_payer_aliases_on_embedding; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payer_aliases_on_embedding ON public.payer_aliases USING hnsw (embedding public.vector_cosine_ops);


--
-- Name: index_payment_allocations_on_invoice_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payment_allocations_on_invoice_id ON public.payment_allocations USING btree (invoice_id);


--
-- Name: index_payment_allocations_on_payment_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payment_allocations_on_payment_id ON public.payment_allocations USING btree (payment_id);


--
-- Name: index_payment_attempts_due; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payment_attempts_due ON public.payment_attempts USING btree (scheduled_for) WHERE ((status)::text = 'scheduled'::text);


--
-- Name: index_payment_attempts_on_invoice_id_and_attempt_no; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_payment_attempts_on_invoice_id_and_attempt_no ON public.payment_attempts USING btree (invoice_id, attempt_no);


--
-- Name: index_payments_on_bank_statement_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payments_on_bank_statement_id ON public.payments USING btree (bank_statement_id);


--
-- Name: index_payments_on_customer_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payments_on_customer_id ON public.payments USING btree (customer_id);


--
-- Name: index_payments_on_match_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payments_on_match_status ON public.payments USING btree (match_status);


--
-- Name: index_payments_on_source_and_provider_ref; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_payments_on_source_and_provider_ref ON public.payments USING btree (source, provider_ref);


--
-- Name: index_payments_to_match; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_payments_to_match ON public.payments USING btree (id) WHERE ((match_status)::text = 'unmatched'::text);


--
-- Name: index_pending_items_on_invoice_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_pending_items_on_invoice_id ON public.pending_items USING btree (invoice_id);


--
-- Name: index_pending_items_on_source_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_pending_items_on_source_key ON public.pending_items USING btree (source_key);


--
-- Name: index_pending_items_on_subscription_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_pending_items_on_subscription_id ON public.pending_items USING btree (subscription_id);


--
-- Name: index_pending_items_uninvoiced; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_pending_items_uninvoiced ON public.pending_items USING btree (customer_id) WHERE (invoice_id IS NULL);


--
-- Name: index_plans_on_code; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_plans_on_code ON public.plans USING btree (code);


--
-- Name: index_revenue_entries_on_invoice_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_revenue_entries_on_invoice_id ON public.revenue_entries USING btree (invoice_id);


--
-- Name: index_revenue_entries_on_month; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_revenue_entries_on_month ON public.revenue_entries USING btree (month);


--
-- Name: index_revenue_entries_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_revenue_entries_unique ON public.revenue_entries USING btree (invoice_line_id, month, credit_note_id) NULLS NOT DISTINCT;


--
-- Name: index_subscription_changes_on_subscription_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_subscription_changes_on_subscription_id ON public.subscription_changes USING btree (subscription_id);


--
-- Name: index_subscriptions_billable; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_subscriptions_billable ON public.subscriptions USING btree (current_period_end) WHERE ((status)::text = ANY (ARRAY[('active'::character varying)::text, ('past_due'::character varying)::text]));


--
-- Name: index_subscriptions_on_customer_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_subscriptions_on_customer_id ON public.subscriptions USING btree (customer_id);


--
-- Name: index_subscriptions_on_plan_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_subscriptions_on_plan_id ON public.subscriptions USING btree (plan_id);


--
-- Name: index_subscriptions_one_live_per_customer; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_subscriptions_one_live_per_customer ON public.subscriptions USING btree (customer_id) WHERE ((status)::text <> 'canceled'::text);


--
-- Name: index_usage_charges_on_invoice_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_usage_charges_on_invoice_id ON public.usage_charges USING btree (invoice_id);


--
-- Name: index_usage_events_rating; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_usage_events_rating ON ONLY public.usage_events USING btree (customer_id, feature_key, occurred_at);


--
-- Name: index_usage_rollups_on_customer_id_and_feature_key_and_hour; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_usage_rollups_on_customer_id_and_feature_key_and_hour ON public.usage_rollups USING btree (customer_id, feature_key, hour);


--
-- Name: index_webhook_deliveries_on_webhook_endpoint_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_webhook_deliveries_on_webhook_endpoint_id ON public.webhook_deliveries USING btree (webhook_endpoint_id);


--
-- Name: usage_events_2026_01_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_01_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_01 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_02_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_02_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_02 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_03_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_03_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_03 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_04_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_04_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_04 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_05_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_05_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_05 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_06_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_06_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_06 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_07_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_07_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_07 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_08_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_08_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_08 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_09_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_09_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_09 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_10_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_10_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_10 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_11_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_11_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_11 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_12_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2026_12_customer_id_feature_key_occurred_at_idx ON public.usage_events_2026_12 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_01_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_01_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_01 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_02_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_02_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_02 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_03_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_03_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_03 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_04_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_04_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_04 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_05_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_05_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_05 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_06_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_06_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_06 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_07_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_07_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_07 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_08_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_08_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_08 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_09_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_09_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_09 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_10_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_10_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_10 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_11_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_11_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_11 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2027_12_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_2027_12_customer_id_feature_key_occurred_at_idx ON public.usage_events_2027_12 USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_default_customer_id_feature_key_occurred_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX usage_events_default_customer_id_feature_key_occurred_at_idx ON public.usage_events_default USING btree (customer_id, feature_key, occurred_at);


--
-- Name: usage_events_2026_01_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_01_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_01_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_01_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_01_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_01_pkey;


--
-- Name: usage_events_2026_02_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_02_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_02_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_02_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_02_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_02_pkey;


--
-- Name: usage_events_2026_03_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_03_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_03_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_03_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_03_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_03_pkey;


--
-- Name: usage_events_2026_04_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_04_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_04_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_04_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_04_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_04_pkey;


--
-- Name: usage_events_2026_05_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_05_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_05_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_05_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_05_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_05_pkey;


--
-- Name: usage_events_2026_06_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_06_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_06_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_06_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_06_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_06_pkey;


--
-- Name: usage_events_2026_07_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_07_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_07_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_07_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_07_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_07_pkey;


--
-- Name: usage_events_2026_08_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_08_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_08_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_08_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_08_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_08_pkey;


--
-- Name: usage_events_2026_09_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_09_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_09_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_09_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_09_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_09_pkey;


--
-- Name: usage_events_2026_10_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_10_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_10_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_10_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_10_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_10_pkey;


--
-- Name: usage_events_2026_11_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_11_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_11_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_11_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_11_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_11_pkey;


--
-- Name: usage_events_2026_12_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2026_12_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2026_12_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2026_12_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2026_12_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2026_12_pkey;


--
-- Name: usage_events_2027_01_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_01_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_01_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_01_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_01_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_01_pkey;


--
-- Name: usage_events_2027_02_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_02_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_02_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_02_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_02_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_02_pkey;


--
-- Name: usage_events_2027_03_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_03_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_03_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_03_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_03_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_03_pkey;


--
-- Name: usage_events_2027_04_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_04_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_04_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_04_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_04_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_04_pkey;


--
-- Name: usage_events_2027_05_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_05_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_05_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_05_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_05_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_05_pkey;


--
-- Name: usage_events_2027_06_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_06_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_06_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_06_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_06_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_06_pkey;


--
-- Name: usage_events_2027_07_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_07_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_07_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_07_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_07_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_07_pkey;


--
-- Name: usage_events_2027_08_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_08_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_08_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_08_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_08_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_08_pkey;


--
-- Name: usage_events_2027_09_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_09_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_09_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_09_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_09_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_09_pkey;


--
-- Name: usage_events_2027_10_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_10_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_10_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_10_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_10_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_10_pkey;


--
-- Name: usage_events_2027_11_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_11_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_11_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_11_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_11_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_11_pkey;


--
-- Name: usage_events_2027_12_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_2027_12_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_2027_12_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_2027_12_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_2027_12_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_2027_12_pkey;


--
-- Name: usage_events_default_customer_id_feature_key_occurred_at_idx; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.index_usage_events_rating ATTACH PARTITION public.usage_events_default_customer_id_feature_key_occurred_at_idx;


--
-- Name: usage_events_default_customer_id_idempotency_key_occurred_a_key; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_idempotent ATTACH PARTITION public.usage_events_default_customer_id_idempotency_key_occurred_a_key;


--
-- Name: usage_events_default_pkey; Type: INDEX ATTACH; Schema: public; Owner: -
--

ALTER INDEX public.usage_events_pkey ATTACH PARTITION public.usage_events_default_pkey;


--
-- Name: credit_notes credit_notes_append_only; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER credit_notes_append_only BEFORE DELETE OR UPDATE ON public.credit_notes FOR EACH ROW EXECUTE FUNCTION public.forbid_mutation();


--
-- Name: invoice_lines invoice_lines_draft_only; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoice_lines_draft_only BEFORE INSERT OR DELETE OR UPDATE ON public.invoice_lines FOR EACH ROW EXECUTE FUNCTION public.guard_invoice_lines();


--
-- Name: invoices invoices_balanced; Type: TRIGGER; Schema: public; Owner: -
--

CREATE CONSTRAINT TRIGGER invoices_balanced AFTER INSERT OR UPDATE ON public.invoices DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.check_invoice_balances();


--
-- Name: invoices invoices_finalized_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER invoices_finalized_immutable BEFORE DELETE OR UPDATE ON public.invoices FOR EACH ROW EXECUTE FUNCTION public.guard_finalized_invoice();


--
-- Name: payment_allocations payment_allocations_append_only; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER payment_allocations_append_only BEFORE DELETE OR UPDATE ON public.payment_allocations FOR EACH ROW EXECUTE FUNCTION public.forbid_mutation();


--
-- Name: revenue_entries revenue_entries_append_only; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER revenue_entries_append_only BEFORE DELETE OR UPDATE ON public.revenue_entries FOR EACH ROW EXECUTE FUNCTION public.forbid_mutation();


--
-- Name: usage_charges usage_charges_no_delete; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER usage_charges_no_delete BEFORE DELETE ON public.usage_charges FOR EACH ROW EXECUTE FUNCTION public.forbid_mutation();


--
-- Name: invoices fk_rails_0d349e632f; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoices
    ADD CONSTRAINT fk_rails_0d349e632f FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: pending_items fk_rails_0ea3ead5e1; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pending_items
    ADD CONSTRAINT fk_rails_0ea3ead5e1 FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id);


--
-- Name: usage_rollups fk_rails_38804a0af1; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_rollups
    ADD CONSTRAINT fk_rails_38804a0af1 FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: webhook_deliveries fk_rails_392378d371; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.webhook_deliveries
    ADD CONSTRAINT fk_rails_392378d371 FOREIGN KEY (webhook_endpoint_id) REFERENCES public.webhook_endpoints(id);


--
-- Name: revenue_entries fk_rails_408a317edd; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.revenue_entries
    ADD CONSTRAINT fk_rails_408a317edd FOREIGN KEY (invoice_line_id) REFERENCES public.invoice_lines(id);


--
-- Name: credit_notes fk_rails_4117574b51; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.credit_notes
    ADD CONSTRAINT fk_rails_4117574b51 FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: invoices fk_rails_457c900f6e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoices
    ADD CONSTRAINT fk_rails_457c900f6e FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id);


--
-- Name: pending_items fk_rails_46fe83435c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pending_items
    ADD CONSTRAINT fk_rails_46fe83435c FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: idempotency_records fk_rails_4a64303ad7; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.idempotency_records
    ADD CONSTRAINT fk_rails_4a64303ad7 FOREIGN KEY (api_key_id) REFERENCES public.api_keys(id);


--
-- Name: subscriptions fk_rails_63d3df128b; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriptions
    ADD CONSTRAINT fk_rails_63d3df128b FOREIGN KEY (plan_id) REFERENCES public.plans(id);


--
-- Name: revenue_entries fk_rails_63d8cef3f6; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.revenue_entries
    ADD CONSTRAINT fk_rails_63d8cef3f6 FOREIGN KEY (credit_note_id) REFERENCES public.credit_notes(id);


--
-- Name: subscriptions fk_rails_66eb6b32c1; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscriptions
    ADD CONSTRAINT fk_rails_66eb6b32c1 FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: payment_allocations fk_rails_6e77ccd439; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_allocations
    ADD CONSTRAINT fk_rails_6e77ccd439 FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: webhook_deliveries fk_rails_7376e05cc2; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.webhook_deliveries
    ADD CONSTRAINT fk_rails_7376e05cc2 FOREIGN KEY (outbox_event_id) REFERENCES public.outbox_events(id);


--
-- Name: payer_aliases fk_rails_7adb2bfa0b; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payer_aliases
    ADD CONSTRAINT fk_rails_7adb2bfa0b FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: usage_charges fk_rails_7f7fde18e8; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_charges
    ADD CONSTRAINT fk_rails_7f7fde18e8 FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id);


--
-- Name: pending_items fk_rails_7fd35f7c50; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pending_items
    ADD CONSTRAINT fk_rails_7fd35f7c50 FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: invoice_lines fk_rails_93b334df88; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.invoice_lines
    ADD CONSTRAINT fk_rails_93b334df88 FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: revenue_entries fk_rails_95a91f65f4; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.revenue_entries
    ADD CONSTRAINT fk_rails_95a91f65f4 FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: payments fk_rails_a10d63f6b8; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT fk_rails_a10d63f6b8 FOREIGN KEY (bank_statement_id) REFERENCES public.bank_statements(id);


--
-- Name: subscription_changes fk_rails_c48763eab3; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.subscription_changes
    ADD CONSTRAINT fk_rails_c48763eab3 FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id);


--
-- Name: metered_components fk_rails_ca68778cd3; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.metered_components
    ADD CONSTRAINT fk_rails_ca68778cd3 FOREIGN KEY (plan_id) REFERENCES public.plans(id);


--
-- Name: payment_attempts fk_rails_cba35add1a; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_attempts
    ADD CONSTRAINT fk_rails_cba35add1a FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: match_suggestions fk_rails_d84c3015b8; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.match_suggestions
    ADD CONSTRAINT fk_rails_d84c3015b8 FOREIGN KEY (payment_id) REFERENCES public.payments(id);


--
-- Name: payments fk_rails_e3a64e537e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT fk_rails_e3a64e537e FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: payment_allocations fk_rails_f28de73578; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payment_allocations
    ADD CONSTRAINT fk_rails_f28de73578 FOREIGN KEY (payment_id) REFERENCES public.payments(id);


--
-- Name: usage_charges fk_rails_fc4f69d932; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.usage_charges
    ADD CONSTRAINT fk_rails_fc4f69d932 FOREIGN KEY (invoice_id) REFERENCES public.invoices(id);


--
-- Name: usage_events usage_events_customer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE public.usage_events
    ADD CONSTRAINT usage_events_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- PostgreSQL database dump complete
--

SET search_path TO "$user", public;

INSERT INTO "schema_migrations" (version) VALUES
('20261208000005'),
('20261208000004'),
('20261208000003'),
('20261208000002'),
('20261208000001');

