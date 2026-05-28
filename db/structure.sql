SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: vector; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA public;


--
-- Name: EXTENSION vector; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION vector IS 'vector data type and ivfflat and hnsw access methods';


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: active_storage_attachments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_attachments (
    id bigint NOT NULL,
    name character varying NOT NULL,
    record_type character varying NOT NULL,
    record_id bigint NOT NULL,
    blob_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: active_storage_attachments_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_attachments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_attachments_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_attachments_id_seq OWNED BY public.active_storage_attachments.id;


--
-- Name: active_storage_blobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_blobs (
    id bigint NOT NULL,
    key character varying NOT NULL,
    filename character varying NOT NULL,
    content_type character varying,
    metadata text,
    service_name character varying NOT NULL,
    byte_size bigint NOT NULL,
    checksum character varying,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: active_storage_blobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_blobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_blobs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_blobs_id_seq OWNED BY public.active_storage_blobs.id;


--
-- Name: active_storage_variant_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_variant_records (
    id bigint NOT NULL,
    blob_id bigint NOT NULL,
    variation_digest character varying NOT NULL
);


--
-- Name: active_storage_variant_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_variant_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_variant_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_variant_records_id_seq OWNED BY public.active_storage_variant_records.id;


--
-- Name: ai_logs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_logs (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    message_id bigint NOT NULL,
    triggering_message_id bigint,
    prompt jsonb DEFAULT '[]'::jsonb NOT NULL,
    response text NOT NULL,
    model character varying(64),
    input_tokens integer DEFAULT 0 NOT NULL,
    output_tokens integer DEFAULT 0 NOT NULL,
    latency_ms integer DEFAULT 0 NOT NULL,
    retrieved_chunk_ids jsonb DEFAULT '[]'::jsonb NOT NULL,
    retrieval_input_tokens integer DEFAULT 0 NOT NULL,
    retrieval_latency_ms integer DEFAULT 0 NOT NULL,
    fallback boolean DEFAULT false NOT NULL,
    error_class character varying(128),
    error_message text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    confidence_score numeric(3,2) DEFAULT 0.5 NOT NULL
);


--
-- Name: ai_logs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ai_logs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ai_logs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ai_logs_id_seq OWNED BY public.ai_logs.id;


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
-- Name: conversations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.conversations (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    customer_id bigint NOT NULL,
    assigned_user_id bigint,
    channel integer DEFAULT 0 NOT NULL,
    status integer DEFAULT 0 NOT NULL,
    started_at timestamp(6) without time zone NOT NULL,
    last_message_at timestamp(6) without time zone,
    closed_at timestamp(6) without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    first_response_at timestamp(6) without time zone,
    first_response_due_at timestamp(6) without time zone,
    sla_breach_notified_at timestamp(6) without time zone,
    CONSTRAINT channel_in_range CHECK (((channel >= 0) AND (channel <= 4))),
    CONSTRAINT status_in_range CHECK (((status >= 0) AND (status <= 2)))
);


--
-- Name: conversations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.conversations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: conversations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.conversations_id_seq OWNED BY public.conversations.id;


--
-- Name: customers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.customers (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    visitor_uuid character varying NOT NULL,
    email character varying,
    name character varying(200),
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    vip boolean DEFAULT false NOT NULL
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
-- Name: document_chunks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_chunks (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    knowledge_source_id bigint NOT NULL,
    embedding public.vector(1536) NOT NULL,
    content text NOT NULL,
    token_count integer NOT NULL,
    chunk_index integer NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: document_chunks_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.document_chunks_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: document_chunks_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.document_chunks_id_seq OWNED BY public.document_chunks.id;


--
-- Name: escalation_rules; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.escalation_rules (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    trigger_type integer NOT NULL,
    action integer NOT NULL,
    threshold numeric(4,2),
    active boolean DEFAULT true NOT NULL,
    name character varying(200) NOT NULL,
    description text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: escalation_rules_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.escalation_rules_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: escalation_rules_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.escalation_rules_id_seq OWNED BY public.escalation_rules.id;


--
-- Name: knowledge_sources; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.knowledge_sources (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    kind integer NOT NULL,
    status integer DEFAULT 0 NOT NULL,
    name character varying(200) NOT NULL,
    source_url character varying(2048),
    content text,
    error_message text,
    processed_at timestamp(6) without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT knowledge_sources_kind_in_range CHECK (((kind >= 0) AND (kind <= 2))),
    CONSTRAINT knowledge_sources_status_in_range CHECK (((status >= 0) AND (status <= 3)))
);


--
-- Name: knowledge_sources_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.knowledge_sources_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: knowledge_sources_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.knowledge_sources_id_seq OWNED BY public.knowledge_sources.id;


--
-- Name: messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.messages (
    id bigint NOT NULL,
    conversation_id bigint NOT NULL,
    sender_type integer NOT NULL,
    sender_user_id bigint,
    sender_customer_id bigint,
    status integer DEFAULT 1 NOT NULL,
    body text NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT sender_columns_match_type CHECK ((((sender_type = 0) AND (sender_customer_id IS NOT NULL) AND (sender_user_id IS NULL)) OR ((sender_type = 1) AND (sender_user_id IS NOT NULL) AND (sender_customer_id IS NULL)) OR ((sender_type = 2) AND (sender_user_id IS NULL) AND (sender_customer_id IS NULL)))),
    CONSTRAINT sender_type_in_range CHECK (((sender_type >= 0) AND (sender_type <= 2))),
    CONSTRAINT status_in_range CHECK (((status >= 0) AND (status <= 2)))
);


--
-- Name: messages_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.messages_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: messages_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.messages_id_seq OWNED BY public.messages.id;


--
-- Name: tickets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tickets (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    conversation_id bigint NOT NULL,
    assigned_user_id bigint,
    status integer DEFAULT 0 NOT NULL,
    priority integer DEFAULT 1 NOT NULL,
    subject character varying(500) NOT NULL,
    reason text,
    escalated_at timestamp(6) without time zone NOT NULL,
    resolved_at timestamp(6) without time zone,
    closed_at timestamp(6) without time zone,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT ticket_priority_in_range CHECK (((priority >= 0) AND (priority <= 3))),
    CONSTRAINT ticket_status_in_range CHECK (((status >= 0) AND (status <= 4)))
);


--
-- Name: org_daily_stats; Type: MATERIALIZED VIEW; Schema: public; Owner: -
--

CREATE MATERIALIZED VIEW public.org_daily_stats AS
 WITH conv_days AS (
         SELECT conversations.organization_id,
            ((conversations.created_at AT TIME ZONE 'UTC'::text))::date AS day,
            count(*) AS conversations_count
           FROM public.conversations
          GROUP BY conversations.organization_id, (((conversations.created_at AT TIME ZONE 'UTC'::text))::date)
        ), msg_days AS (
         SELECT c.organization_id,
            ((m.created_at AT TIME ZONE 'UTC'::text))::date AS day,
            count(*) AS messages_count
           FROM (public.messages m
             JOIN public.conversations c ON ((c.id = m.conversation_id)))
          GROUP BY c.organization_id, (((m.created_at AT TIME ZONE 'UTC'::text))::date)
        ), ticket_days AS (
         SELECT tickets.organization_id,
            ((tickets.created_at AT TIME ZONE 'UTC'::text))::date AS day,
            count(*) AS tickets_count
           FROM public.tickets
          GROUP BY tickets.organization_id, (((tickets.created_at AT TIME ZONE 'UTC'::text))::date)
        ), ai_log_days AS (
         SELECT ai_logs.organization_id,
            ((ai_logs.created_at AT TIME ZONE 'UTC'::text))::date AS day,
            count(*) AS ai_logs_count,
            count(*) FILTER (WHERE (ai_logs.fallback = true)) AS ai_fallbacks_count
           FROM public.ai_logs
          GROUP BY ai_logs.organization_id, (((ai_logs.created_at AT TIME ZONE 'UTC'::text))::date)
        ), frt_days AS (
         SELECT conversations.organization_id,
            ((conversations.created_at AT TIME ZONE 'UTC'::text))::date AS day,
            percentile_cont((0.5)::double precision) WITHIN GROUP (ORDER BY ((EXTRACT(epoch FROM (conversations.first_response_at - conversations.created_at)))::double precision)) AS median_first_response_seconds
           FROM public.conversations
          WHERE (conversations.first_response_at IS NOT NULL)
          GROUP BY conversations.organization_id, (((conversations.created_at AT TIME ZONE 'UTC'::text))::date)
        ), sla_days AS (
         SELECT conversations.organization_id,
            ((conversations.created_at AT TIME ZONE 'UTC'::text))::date AS day,
            count(*) FILTER (WHERE (conversations.first_response_due_at IS NOT NULL)) AS sla_tracked_count,
            count(*) FILTER (WHERE ((conversations.first_response_due_at IS NOT NULL) AND (conversations.first_response_at IS NOT NULL) AND (conversations.first_response_at <= conversations.first_response_due_at))) AS sla_met_count
           FROM public.conversations
          GROUP BY conversations.organization_id, (((conversations.created_at AT TIME ZONE 'UTC'::text))::date)
        ), spine AS (
         SELECT DISTINCT all_days.organization_id,
            all_days.day
           FROM ( SELECT conv_days.organization_id,
                    conv_days.day
                   FROM conv_days
                UNION
                 SELECT ticket_days.organization_id,
                    ticket_days.day
                   FROM ticket_days
                UNION
                 SELECT ai_log_days.organization_id,
                    ai_log_days.day
                   FROM ai_log_days) all_days
        )
 SELECT s.organization_id,
    s.day,
    COALESCE(cd.conversations_count, (0)::bigint) AS conversations_count,
    COALESCE(md.messages_count, (0)::bigint) AS messages_count,
    COALESCE(td.tickets_count, (0)::bigint) AS tickets_count,
    COALESCE(ad.ai_logs_count, (0)::bigint) AS ai_logs_count,
    COALESCE(ad.ai_fallbacks_count, (0)::bigint) AS ai_fallbacks_count,
    fd.median_first_response_seconds,
    COALESCE(sd.sla_tracked_count, (0)::bigint) AS sla_tracked_count,
    COALESCE(sd.sla_met_count, (0)::bigint) AS sla_met_count
   FROM ((((((spine s
     LEFT JOIN conv_days cd ON (((cd.organization_id = s.organization_id) AND (cd.day = s.day))))
     LEFT JOIN msg_days md ON (((md.organization_id = s.organization_id) AND (md.day = s.day))))
     LEFT JOIN ticket_days td ON (((td.organization_id = s.organization_id) AND (td.day = s.day))))
     LEFT JOIN ai_log_days ad ON (((ad.organization_id = s.organization_id) AND (ad.day = s.day))))
     LEFT JOIN frt_days fd ON (((fd.organization_id = s.organization_id) AND (fd.day = s.day))))
     LEFT JOIN sla_days sd ON (((sd.organization_id = s.organization_id) AND (sd.day = s.day))))
  WITH NO DATA;


--
-- Name: organizations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.organizations (
    id bigint NOT NULL,
    name character varying NOT NULL,
    slug character varying NOT NULL,
    plan integer DEFAULT 0 NOT NULL,
    status integer DEFAULT 0 NOT NULL,
    trial_ends_at timestamp(6) without time zone,
    platform boolean DEFAULT false NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    chat_model character varying(64) DEFAULT 'gpt-4o-mini'::character varying NOT NULL
);


--
-- Name: organizations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.organizations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: organizations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.organizations_id_seq OWNED BY public.organizations.id;


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    version character varying NOT NULL
);


--
-- Name: sla_policies; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sla_policies (
    id bigint NOT NULL,
    organization_id bigint NOT NULL,
    priority integer NOT NULL,
    first_response_target_minutes integer NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: sla_policies_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.sla_policies_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sla_policies_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.sla_policies_id_seq OWNED BY public.sla_policies.id;


--
-- Name: tickets_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.tickets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: tickets_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.tickets_id_seq OWNED BY public.tickets.id;


--
-- Name: users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.users (
    id bigint NOT NULL,
    email character varying DEFAULT ''::character varying NOT NULL,
    name character varying DEFAULT ''::character varying NOT NULL,
    role integer DEFAULT 2 NOT NULL,
    organization_id bigint NOT NULL,
    encrypted_password character varying DEFAULT ''::character varying NOT NULL,
    reset_password_token character varying,
    reset_password_sent_at timestamp(6) without time zone,
    remember_created_at timestamp(6) without time zone,
    sign_in_count integer DEFAULT 0 NOT NULL,
    current_sign_in_at timestamp(6) without time zone,
    last_sign_in_at timestamp(6) without time zone,
    current_sign_in_ip character varying,
    last_sign_in_ip character varying,
    confirmation_token character varying,
    confirmed_at timestamp(6) without time zone,
    confirmation_sent_at timestamp(6) without time zone,
    unconfirmed_email character varying,
    failed_attempts integer DEFAULT 0 NOT NULL,
    unlock_token character varying,
    locked_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    jti character varying NOT NULL
);


--
-- Name: users_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.users_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: users_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.users_id_seq OWNED BY public.users.id;


--
-- Name: active_storage_attachments id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments ALTER COLUMN id SET DEFAULT nextval('public.active_storage_attachments_id_seq'::regclass);


--
-- Name: active_storage_blobs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_blobs ALTER COLUMN id SET DEFAULT nextval('public.active_storage_blobs_id_seq'::regclass);


--
-- Name: active_storage_variant_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records ALTER COLUMN id SET DEFAULT nextval('public.active_storage_variant_records_id_seq'::regclass);


--
-- Name: ai_logs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_logs ALTER COLUMN id SET DEFAULT nextval('public.ai_logs_id_seq'::regclass);


--
-- Name: conversations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversations ALTER COLUMN id SET DEFAULT nextval('public.conversations_id_seq'::regclass);


--
-- Name: customers id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customers ALTER COLUMN id SET DEFAULT nextval('public.customers_id_seq'::regclass);


--
-- Name: document_chunks id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks ALTER COLUMN id SET DEFAULT nextval('public.document_chunks_id_seq'::regclass);


--
-- Name: escalation_rules id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.escalation_rules ALTER COLUMN id SET DEFAULT nextval('public.escalation_rules_id_seq'::regclass);


--
-- Name: knowledge_sources id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources ALTER COLUMN id SET DEFAULT nextval('public.knowledge_sources_id_seq'::regclass);


--
-- Name: messages id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages ALTER COLUMN id SET DEFAULT nextval('public.messages_id_seq'::regclass);


--
-- Name: organizations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.organizations ALTER COLUMN id SET DEFAULT nextval('public.organizations_id_seq'::regclass);


--
-- Name: sla_policies id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sla_policies ALTER COLUMN id SET DEFAULT nextval('public.sla_policies_id_seq'::regclass);


--
-- Name: tickets id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets ALTER COLUMN id SET DEFAULT nextval('public.tickets_id_seq'::regclass);


--
-- Name: users id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users ALTER COLUMN id SET DEFAULT nextval('public.users_id_seq'::regclass);


--
-- Name: active_storage_attachments active_storage_attachments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments
    ADD CONSTRAINT active_storage_attachments_pkey PRIMARY KEY (id);


--
-- Name: active_storage_blobs active_storage_blobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_blobs
    ADD CONSTRAINT active_storage_blobs_pkey PRIMARY KEY (id);


--
-- Name: active_storage_variant_records active_storage_variant_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records
    ADD CONSTRAINT active_storage_variant_records_pkey PRIMARY KEY (id);


--
-- Name: ai_logs ai_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_logs
    ADD CONSTRAINT ai_logs_pkey PRIMARY KEY (id);


--
-- Name: ar_internal_metadata ar_internal_metadata_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ar_internal_metadata
    ADD CONSTRAINT ar_internal_metadata_pkey PRIMARY KEY (key);


--
-- Name: conversations conversations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversations
    ADD CONSTRAINT conversations_pkey PRIMARY KEY (id);


--
-- Name: customers customers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customers
    ADD CONSTRAINT customers_pkey PRIMARY KEY (id);


--
-- Name: document_chunks document_chunks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks
    ADD CONSTRAINT document_chunks_pkey PRIMARY KEY (id);


--
-- Name: escalation_rules escalation_rules_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.escalation_rules
    ADD CONSTRAINT escalation_rules_pkey PRIMARY KEY (id);


--
-- Name: knowledge_sources knowledge_sources_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources
    ADD CONSTRAINT knowledge_sources_pkey PRIMARY KEY (id);


--
-- Name: messages messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_pkey PRIMARY KEY (id);


--
-- Name: organizations organizations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.organizations
    ADD CONSTRAINT organizations_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: sla_policies sla_policies_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sla_policies
    ADD CONSTRAINT sla_policies_pkey PRIMARY KEY (id);


--
-- Name: tickets tickets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT tickets_pkey PRIMARY KEY (id);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);


--
-- Name: idx_ai_logs_low_confidence; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ai_logs_low_confidence ON public.ai_logs USING btree (organization_id, confidence_score) WHERE (confidence_score < 0.80);


--
-- Name: idx_conversations_pending_sla; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_conversations_pending_sla ON public.conversations USING btree (organization_id, first_response_due_at) WHERE (first_response_at IS NULL);


--
-- Name: idx_customers_vip; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_customers_vip ON public.customers USING btree (organization_id) WHERE (vip = true);


--
-- Name: idx_escalation_rules_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_escalation_rules_active ON public.escalation_rules USING btree (organization_id, active) WHERE (active = true);


--
-- Name: idx_escalation_rules_org_trigger; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_escalation_rules_org_trigger ON public.escalation_rules USING btree (organization_id, trigger_type);


--
-- Name: idx_sla_policies_org_priority; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_sla_policies_org_priority ON public.sla_policies USING btree (organization_id, priority);


--
-- Name: index_active_storage_attachments_on_blob_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_active_storage_attachments_on_blob_id ON public.active_storage_attachments USING btree (blob_id);


--
-- Name: index_active_storage_attachments_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_attachments_uniqueness ON public.active_storage_attachments USING btree (record_type, record_id, name, blob_id);


--
-- Name: index_active_storage_blobs_on_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_blobs_on_key ON public.active_storage_blobs USING btree (key);


--
-- Name: index_active_storage_variant_records_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_variant_records_uniqueness ON public.active_storage_variant_records USING btree (blob_id, variation_digest);


--
-- Name: index_ai_logs_fallbacks; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_logs_fallbacks ON public.ai_logs USING btree (organization_id, created_at DESC) WHERE (fallback = true);


--
-- Name: index_ai_logs_on_message_id_unique; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_ai_logs_on_message_id_unique ON public.ai_logs USING btree (message_id);


--
-- Name: index_ai_logs_on_org_and_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_logs_on_org_and_created ON public.ai_logs USING btree (organization_id, created_at DESC);


--
-- Name: index_ai_logs_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_logs_on_organization_id ON public.ai_logs USING btree (organization_id);


--
-- Name: index_ai_logs_on_triggering_message_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_logs_on_triggering_message_id ON public.ai_logs USING btree (triggering_message_id);


--
-- Name: index_conversations_on_assigned_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversations_on_assigned_user_id ON public.conversations USING btree (assigned_user_id);


--
-- Name: index_conversations_on_assigned_user_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversations_on_assigned_user_status ON public.conversations USING btree (assigned_user_id, status) WHERE (assigned_user_id IS NOT NULL);


--
-- Name: index_conversations_on_customer_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversations_on_customer_id ON public.conversations USING btree (customer_id);


--
-- Name: index_conversations_on_customer_status_last_msg; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversations_on_customer_status_last_msg ON public.conversations USING btree (customer_id, status, last_message_at);


--
-- Name: index_conversations_on_org_status_last_msg; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversations_on_org_status_last_msg ON public.conversations USING btree (organization_id, status, last_message_at DESC);


--
-- Name: index_conversations_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_conversations_on_organization_id ON public.conversations USING btree (organization_id);


--
-- Name: index_customers_on_org_and_lower_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_customers_on_org_and_lower_email ON public.customers USING btree (organization_id, lower((email)::text)) WHERE (email IS NOT NULL);


--
-- Name: index_customers_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customers_on_organization_id ON public.customers USING btree (organization_id);


--
-- Name: index_customers_on_organization_id_and_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_customers_on_organization_id_and_created_at ON public.customers USING btree (organization_id, created_at);


--
-- Name: index_customers_on_visitor_uuid; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_customers_on_visitor_uuid ON public.customers USING btree (visitor_uuid);


--
-- Name: index_document_chunks_embedding_hnsw; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_document_chunks_embedding_hnsw ON public.document_chunks USING hnsw (embedding public.vector_cosine_ops);


--
-- Name: index_document_chunks_on_knowledge_source_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_document_chunks_on_knowledge_source_id ON public.document_chunks USING btree (knowledge_source_id);


--
-- Name: index_document_chunks_on_org_and_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_document_chunks_on_org_and_created ON public.document_chunks USING btree (organization_id, created_at DESC);


--
-- Name: index_document_chunks_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_document_chunks_on_organization_id ON public.document_chunks USING btree (organization_id);


--
-- Name: index_document_chunks_on_source_and_index; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_document_chunks_on_source_and_index ON public.document_chunks USING btree (knowledge_source_id, chunk_index);


--
-- Name: index_escalation_rules_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_escalation_rules_on_organization_id ON public.escalation_rules USING btree (organization_id);


--
-- Name: index_knowledge_sources_on_org_kind; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_knowledge_sources_on_org_kind ON public.knowledge_sources USING btree (organization_id, kind);


--
-- Name: index_knowledge_sources_on_org_status_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_knowledge_sources_on_org_status_created ON public.knowledge_sources USING btree (organization_id, status, created_at DESC);


--
-- Name: index_knowledge_sources_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_knowledge_sources_on_organization_id ON public.knowledge_sources USING btree (organization_id);


--
-- Name: index_knowledge_sources_pending; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_knowledge_sources_pending ON public.knowledge_sources USING btree (id) WHERE (status = 0);


--
-- Name: index_messages_on_conversation_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_messages_on_conversation_created ON public.messages USING btree (conversation_id, created_at);


--
-- Name: index_messages_on_sender_customer; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_messages_on_sender_customer ON public.messages USING btree (sender_customer_id) WHERE (sender_customer_id IS NOT NULL);


--
-- Name: index_messages_on_sender_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_messages_on_sender_user ON public.messages USING btree (sender_user_id) WHERE (sender_user_id IS NOT NULL);


--
-- Name: index_messages_pending_by_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_messages_pending_by_created ON public.messages USING btree (status, created_at) WHERE (status = 0);


--
-- Name: index_organizations_on_platform; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_organizations_on_platform ON public.organizations USING btree (platform) WHERE (platform = true);


--
-- Name: index_organizations_on_slug; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_organizations_on_slug ON public.organizations USING btree (slug);


--
-- Name: index_sla_policies_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_sla_policies_on_organization_id ON public.sla_policies USING btree (organization_id);


--
-- Name: index_tickets_on_assigned_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_tickets_on_assigned_user_id ON public.tickets USING btree (assigned_user_id);


--
-- Name: index_tickets_on_assignee_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_tickets_on_assignee_status ON public.tickets USING btree (assigned_user_id, status) WHERE (assigned_user_id IS NOT NULL);


--
-- Name: index_tickets_on_conversation_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_tickets_on_conversation_id ON public.tickets USING btree (conversation_id);


--
-- Name: index_tickets_on_org_status_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_tickets_on_org_status_created ON public.tickets USING btree (organization_id, status, created_at DESC);


--
-- Name: index_tickets_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_tickets_on_organization_id ON public.tickets USING btree (organization_id);


--
-- Name: index_users_on_confirmation_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_confirmation_token ON public.users USING btree (confirmation_token);


--
-- Name: index_users_on_jti; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_jti ON public.users USING btree (jti);


--
-- Name: index_users_on_organization_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_users_on_organization_id ON public.users USING btree (organization_id);


--
-- Name: index_users_on_organization_id_and_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_organization_id_and_email ON public.users USING btree (organization_id, email);


--
-- Name: index_users_on_reset_password_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_reset_password_token ON public.users USING btree (reset_password_token);


--
-- Name: index_users_on_unlock_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_unlock_token ON public.users USING btree (unlock_token);


--
-- Name: org_daily_stats_pkey; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX org_daily_stats_pkey ON public.org_daily_stats USING btree (organization_id, day);


--
-- Name: tickets fk_rails_17df0eaa94; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT fk_rails_17df0eaa94 FOREIGN KEY (assigned_user_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: escalation_rules fk_rails_19986e9940; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.escalation_rules
    ADD CONSTRAINT fk_rails_19986e9940 FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;


--
-- Name: ai_logs fk_rails_256677495b; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_logs
    ADD CONSTRAINT fk_rails_256677495b FOREIGN KEY (message_id) REFERENCES public.messages(id) ON DELETE CASCADE;


--
-- Name: document_chunks fk_rails_2685223853; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks
    ADD CONSTRAINT fk_rails_2685223853 FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- Name: messages fk_rails_3197d016f7; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT fk_rails_3197d016f7 FOREIGN KEY (sender_user_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: messages fk_rails_36901ffad0; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT fk_rails_36901ffad0 FOREIGN KEY (sender_customer_id) REFERENCES public.customers(id) ON DELETE SET NULL;


--
-- Name: conversations fk_rails_435181481e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversations
    ADD CONSTRAINT fk_rails_435181481e FOREIGN KEY (assigned_user_id) REFERENCES public.users(id);


--
-- Name: ai_logs fk_rails_56525f2550; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_logs
    ADD CONSTRAINT fk_rails_56525f2550 FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- Name: customers fk_rails_58234c715e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.customers
    ADD CONSTRAINT fk_rails_58234c715e FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- Name: knowledge_sources fk_rails_668b53f8b0; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources
    ADD CONSTRAINT fk_rails_668b53f8b0 FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- Name: sla_policies fk_rails_7f66676233; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sla_policies
    ADD CONSTRAINT fk_rails_7f66676233 FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE;


--
-- Name: messages fk_rails_7f927086d2; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT fk_rails_7f927086d2 FOREIGN KEY (conversation_id) REFERENCES public.conversations(id);


--
-- Name: active_storage_variant_records fk_rails_993965df05; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records
    ADD CONSTRAINT fk_rails_993965df05 FOREIGN KEY (blob_id) REFERENCES public.active_storage_blobs(id);


--
-- Name: conversations fk_rails_a72440fed6; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversations
    ADD CONSTRAINT fk_rails_a72440fed6 FOREIGN KEY (customer_id) REFERENCES public.customers(id);


--
-- Name: tickets fk_rails_b62b455ecb; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT fk_rails_b62b455ecb FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- Name: active_storage_attachments fk_rails_c3b3935057; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments
    ADD CONSTRAINT fk_rails_c3b3935057 FOREIGN KEY (blob_id) REFERENCES public.active_storage_blobs(id);


--
-- Name: ai_logs fk_rails_c7eab29374; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_logs
    ADD CONSTRAINT fk_rails_c7eab29374 FOREIGN KEY (triggering_message_id) REFERENCES public.messages(id) ON DELETE SET NULL;


--
-- Name: tickets fk_rails_cb414efb78; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tickets
    ADD CONSTRAINT fk_rails_cb414efb78 FOREIGN KEY (conversation_id) REFERENCES public.conversations(id);


--
-- Name: users fk_rails_d7b9ff90af; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT fk_rails_d7b9ff90af FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- Name: document_chunks fk_rails_ee2c26fc62; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks
    ADD CONSTRAINT fk_rails_ee2c26fc62 FOREIGN KEY (knowledge_source_id) REFERENCES public.knowledge_sources(id) ON DELETE CASCADE;


--
-- Name: conversations fk_rails_f8cc8553d4; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.conversations
    ADD CONSTRAINT fk_rails_f8cc8553d4 FOREIGN KEY (organization_id) REFERENCES public.organizations(id);


--
-- PostgreSQL database dump complete
--

SET search_path TO "$user", public;

INSERT INTO "schema_migrations" (version) VALUES
('20260525064100'),
('20260522012250'),
('20260522010709'),
('20260521184340'),
('20260521183201'),
('20260521181246'),
('20260521175902'),
('20260521150000'),
('20260521140000'),
('20260521130000'),
('20260521120200'),
('20260521120100'),
('20260521120000'),
('20260520170000'),
('20260520160000'),
('20260520150000'),
('20260520140000'),
('20260520130000'),
('20260520120100'),
('20260520120000');

