-- ============================================================================
-- 빈티지 라이브 쇼핑 플랫폼 — DB 스키마 v1.0 (PostgreSQL 16+)
-- 문서: docs/DB_스키마_최종_v1.0.md  ← 반드시 함께 수정할 것
-- 규약: 금액 BIGINT(원) / 시각 TIMESTAMPTZ(UTC) / 상태 TEXT+CHECK / PK BIGINT IDENTITY
-- ============================================================================

-- pgvector: 이미지 유사도 검색용. P0 마이그레이션에 미리 포함(결정 #5)
CREATE EXTENSION IF NOT EXISTS vector;

-- updated_at 자동 갱신 트리거 함수 (공용)
CREATE OR REPLACE FUNCTION set_updated_at() RETURNS trigger AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- 1. AUTH
-- ============================================================================

-- [P0] AUTH-01, AUTH-02
CREATE TABLE users (
  id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  email             TEXT,
  password_hash     TEXT,                    -- 이메일 가입만. bcrypt/argon2
  provider          TEXT NOT NULL DEFAULT 'email'
                    CHECK (provider IN ('email', 'kakao', 'google')),
  provider_uid      TEXT,
  nickname          TEXT NOT NULL,
  role              TEXT NOT NULL DEFAULT 'buyer'  -- 최소 역할 구분 (AUTH-02 전체 RBAC은 제거)
                    CHECK (role IN ('buyer', 'seller', 'admin')),
  phone             TEXT,                    -- 암호화 대상(NFR-08), P1 본인인증
  phone_verified_at TIMESTAMPTZ,
  status            TEXT NOT NULL DEFAULT 'active'
                    CHECK (status IN ('active', 'suspended', 'withdrawn')),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX uq_users_email ON users (email) WHERE email IS NOT NULL;
CREATE UNIQUE INDEX uq_users_provider ON users (provider, provider_uid)
  WHERE provider_uid IS NOT NULL;
CREATE TRIGGER trg_users_updated BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [P1] AUTH-03, AUTH-04 — 판매자 입점·정산 (암호화 필수 컬럼 포함)
CREATE TABLE seller_profiles (
  user_id          BIGINT PRIMARY KEY REFERENCES users(id),
  business_reg_no  TEXT,                     -- 암호화
  mail_order_no    TEXT,
  bank_code        TEXT,                     -- 암호화
  account_no       TEXT,                     -- 암호화
  account_holder   TEXT,                     -- 암호화
  approval_status  TEXT NOT NULL DEFAULT 'pending'
                   CHECK (approval_status IN ('pending', 'approved', 'rejected', 'suspended')),
  approved_at      TIMESTAMPTZ,
  approved_by      BIGINT REFERENCES users(id),
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TRIGGER trg_seller_profiles_updated BEFORE UPDATE ON seller_profiles
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ============================================================================
-- 2. LIVE
-- ============================================================================

-- [P0] LIVE-02, LIVE-04, VIEW-03
CREATE TABLE broadcasts (
  id                BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  public_id         UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  seller_id         BIGINT NOT NULL REFERENCES users(id),
  title             TEXT NOT NULL,
  thumbnail_s3_key  TEXT,
  status            TEXT NOT NULL DEFAULT 'scheduled'
                    CHECK (status IN ('scheduled', 'live', 'ended')),
  scheduled_at      TIMESTAMPTZ,
  started_at        TIMESTAMPTZ,
  ended_at          TIMESTAMPTZ,
  livekit_room      TEXT UNIQUE,
  peak_viewers      INT NOT NULL DEFAULT 0,  -- 종료 시 Redis 체크포인트
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_broadcasts_list ON broadcasts (status, scheduled_at DESC);
CREATE INDEX ix_broadcasts_seller ON broadcasts (seller_id, created_at DESC);
CREATE TRIGGER trg_broadcasts_updated BEFORE UPDATE ON broadcasts
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- ============================================================================
-- 3. PROD  (orders보다 먼저 — FK 순서)
-- ============================================================================

-- [P0] PROD-01~06
CREATE TABLE products (
  id                  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  public_id           UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  seller_id           BIGINT NOT NULL REFERENCES users(id),
  broadcast_id        BIGINT REFERENCES broadcasts(id),  -- NULL 허용: 방송 종료 후 생존(PROD-06)
  title               TEXT NOT NULL,
  description         TEXT,
  price               BIGINT NOT NULL CHECK (price > 0), -- 원 단위
  attributes          JSONB NOT NULL DEFAULT '{}',       -- 색상/소재/사이즈/브랜드/연식
  condition_note      TEXT,
  defects_confirmed   BOOLEAN NOT NULL DEFAULT false,    -- PROD-07
  thumbnail_s3_key    TEXT,
  status              TEXT NOT NULL DEFAULT 'draft'
                      CHECK (status IN ('draft', 'on_sale', 'reserved', 'sold', 'canceled')),
  ai_assisted         BOOLEAN NOT NULL DEFAULT false,    -- AI-09 배지
  broadcast_offset_ms INT,                               -- VOD-03 타임스탬프 점프
  published_at        TIMESTAMPTZ,
  sold_at             TIMESTAMPTZ,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- 재고 컬럼 없음: 1점물 전제(PROD-01)
CREATE INDEX ix_products_broadcast ON products (broadcast_id, status);
CREATE INDEX ix_products_seller ON products (seller_id, created_at DESC);
CREATE INDEX ix_products_shop ON products (status, published_at DESC);  -- PROD-06 일반 판매
CREATE TRIGGER trg_products_updated BEFORE UPDATE ON products
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [P0]
CREATE TABLE product_images (
  id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  product_id  BIGINT NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  s3_key      TEXT NOT NULL,
  sort_order  INT NOT NULL DEFAULT 0,
  source      TEXT NOT NULL DEFAULT 'upload'
              CHECK (source IN ('keyframe', 'upload')),  -- AI 키프레임 출처 구분
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_product_images ON product_images (product_id, sort_order);

-- [P0] PROD-03, ADMIN-04 — 상태는 이력으로
CREATE TABLE product_status_history (
  id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  product_id  BIGINT NOT NULL REFERENCES products(id),
  from_status TEXT,
  to_status   TEXT NOT NULL,
  actor_type  TEXT NOT NULL CHECK (actor_type IN ('seller', 'buyer', 'system', 'admin')),
  actor_id    BIGINT,
  reason      TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_psh ON product_status_history (product_id, created_at);

-- ============================================================================
-- 4. CHAT
-- ============================================================================

-- [P0] CHAT-01~03
CREATE TABLE chat_messages (
  id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  broadcast_id  BIGINT NOT NULL REFERENCES broadcasts(id),
  user_id       BIGINT REFERENCES users(id),   -- NULL = 시스템 메시지
  type          TEXT NOT NULL DEFAULT 'user' CHECK (type IN ('user', 'system')),
  content       TEXT NOT NULL,
  product_id    BIGINT REFERENCES products(id), -- "△△를 구매했습니다" 연결(CHAT-02)
  deleted_at    TIMESTAMPTZ,                    -- P1 모더레이션(CHAT-04). 원문 보존
  deleted_by    BIGINT REFERENCES users(id),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_chat ON chat_messages (broadcast_id, created_at);

-- [P1] CHAT-05
CREATE TABLE banned_words (
  id        BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  word      TEXT NOT NULL UNIQUE,
  severity  TEXT NOT NULL DEFAULT 'block' CHECK (severity IN ('block', 'mask')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 5. AI  ⭐ AI팀 협업 인터페이스 (draft_json 스키마: 문서 §9)
-- ============================================================================

-- [P0] AI-02, AI-04 — 트리거 순간에만 1회 저장 (실시간 청크는 Redis)
CREATE TABLE stt_transcripts (
  id                 BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  broadcast_id       BIGINT NOT NULL REFERENCES broadcasts(id),
  text               TEXT NOT NULL,           -- 트리거 직전 60초 병합본(결정 #4)
  window_started_at  TIMESTAMPTZ,
  window_ended_at    TIMESTAMPTZ,
  offset_ms_start    INT,                     -- 방송 시작 기준 (VOD-03)
  offset_ms_end      INT,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_stt ON stt_transcripts (broadcast_id, created_at);

-- [P0] AI-03~10, AI-13~14
CREATE TABLE ai_extractions (
  id                 BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  broadcast_id       BIGINT NOT NULL REFERENCES broadcasts(id),
  product_id         BIGINT REFERENCES products(id),        -- 승인·게시 후 연결
  stt_transcript_id  BIGINT REFERENCES stt_transcripts(id), -- 근거 발화(AI-06)
  trigger_type       TEXT NOT NULL
                     CHECK (trigger_type IN ('voice', 'button', 'auto')), -- P0=voice
  keyframe_s3_keys   TEXT[] NOT NULL DEFAULT '{}',          -- AI-03 프레임 2~3장
  draft_json         JSONB NOT NULL,                        -- AI 초안 (문서 §9 계약)
  final_json         JSONB,                                 -- 판매자 수정본 (ADMIN-05 비교쌍)
  status             TEXT NOT NULL DEFAULT 'pending'
                     CHECK (status IN ('pending', 'approved', 'rejected', 'expired')),
  model              TEXT NOT NULL,                         -- AI-14
  prompt_version     TEXT NOT NULL,
  confidence         REAL,                                  -- AI-06 필수
  latency_ms         INT,                                   -- NFR-04 모니터링
  cost_usd_micro     BIGINT,                                -- AI-13 (마이크로달러)
  created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
  decided_at         TIMESTAMPTZ
);
CREATE INDEX ix_ai_ext_broadcast ON ai_extractions (broadcast_id, created_at DESC);
CREATE INDEX ix_ai_ext_status ON ai_extractions (status);

-- ============================================================================
-- 6. ORD  ⭐ 중복 판매 0건 (NFR-05)
-- ============================================================================

-- [P0] 명세 §7: 장바구니 대신 위시리스트
CREATE TABLE wishlists (
  user_id     BIGINT NOT NULL REFERENCES users(id),
  product_id  BIGINT NOT NULL REFERENCES products(id),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, product_id)
);

-- [P0] ORD-01~03, ORD-08
CREATE TABLE reservations (
  id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  product_id  BIGINT NOT NULL REFERENCES products(id),
  user_id     BIGINT NOT NULL REFERENCES users(id),
  status      TEXT NOT NULL DEFAULT 'active'
              CHECK (status IN ('active', 'expired', 'converted', 'canceled')),
  expires_at  TIMESTAMPTZ NOT NULL,           -- 생성 +3분 (ORD-02)
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- ⭐ 동시 선점 1인 보장 (2차 방어선)
CREATE UNIQUE INDEX uq_reservations_active
  ON reservations (product_id) WHERE status = 'active';
CREATE INDEX ix_reservations_sweep ON reservations (expires_at) WHERE status = 'active';

-- [P0] ORD-04~08 (토스 TEST API / 배송비 무료)
CREATE TABLE orders (
  id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  public_id        UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),  -- 토스 orderId
  product_id       BIGINT NOT NULL REFERENCES products(id),
  buyer_id         BIGINT NOT NULL REFERENCES users(id),
  seller_id        BIGINT NOT NULL REFERENCES users(id),   -- 비정규화(정산·조회)
  reservation_id   BIGINT REFERENCES reservations(id),
  amount           BIGINT NOT NULL CHECK (amount > 0),     -- 배송비 무료 → 상품가=결제가
  status           TEXT NOT NULL DEFAULT 'pending_payment'
                   CHECK (status IN ('pending_payment', 'paid', 'shipped',
                                     'delivered', 'canceled', 'refunded')),
  payment_key      TEXT,                                   -- 토스 paymentKey (카드정보 비저장)
  recipient_name   TEXT,                                   -- ORD-07 배송지 (암호화 대상)
  recipient_phone  TEXT,
  recipient_addr1  TEXT,
  recipient_addr2  TEXT,
  recipient_zip    TEXT,
  paid_at          TIMESTAMPTZ,
  canceled_at      TIMESTAMPTZ,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- ⭐⭐ 중복 판매 0건의 최종 물리 보증 (3차 방어선)
CREATE UNIQUE INDEX uq_orders_active_product ON orders (product_id)
  WHERE status IN ('pending_payment', 'paid', 'shipped', 'delivered');
CREATE INDEX ix_orders_buyer ON orders (buyer_id, created_at DESC);   -- ORD-09
CREATE INDEX ix_orders_seller ON orders (seller_id, created_at DESC);
CREATE TRIGGER trg_orders_updated BEFORE UPDATE ON orders
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- [P0] ORD-05, ORD-06 — 웹훅 멱등
CREATE TABLE payment_events (
  id               BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_id         BIGINT REFERENCES orders(id),  -- 매칭 실패 웹훅도 일단 저장
  provider         TEXT NOT NULL DEFAULT 'toss',
  event_type       TEXT NOT NULL,                 -- PAYMENT.DONE / PAYMENT.CANCELED ...
  idempotency_key  TEXT NOT NULL UNIQUE,          -- ⭐ 중복 수신 방어 (INSERT 충돌=중복=무시)
  payload          JSONB NOT NULL,                -- 원문 전체 (분쟁·디버깅)
  processed_at     TIMESTAMPTZ,                   -- NULL = 미처리 (재처리 큐)
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_payment_events_order ON payment_events (order_id);
CREATE INDEX ix_payment_events_pending ON payment_events (created_at)
  WHERE processed_at IS NULL;

-- [P1] ORD-10
CREATE TABLE shipments (
  id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_id     BIGINT NOT NULL UNIQUE REFERENCES orders(id),
  carrier      TEXT,
  tracking_no  TEXT,
  shipped_at   TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- [P1] ORD-12
CREATE TABLE settlements (
  id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  seller_id   BIGINT NOT NULL REFERENCES users(id),
  order_id    BIGINT NOT NULL UNIQUE REFERENCES orders(id),
  gross       BIGINT NOT NULL,   -- 판매금액
  fee         BIGINT NOT NULL,   -- 수수료
  net         BIGINT NOT NULL,   -- 지급액
  status      TEXT NOT NULL DEFAULT 'pending'
              CHECK (status IN ('pending', 'paid', 'held')),
  settled_at  TIMESTAMPTZ,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_settlements_seller ON settlements (seller_id, status);

-- ============================================================================
-- 7. VOD [P1]
-- ============================================================================

-- [P1] VOD-01 (타임스탬프 점프는 products.broadcast_offset_ms 활용)
CREATE TABLE recordings (
  id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  broadcast_id  BIGINT NOT NULL REFERENCES broadcasts(id),
  egress_id     TEXT,
  s3_key        TEXT,
  duration_ms   BIGINT,
  status        TEXT NOT NULL DEFAULT 'recording'
                CHECK (status IN ('recording', 'done', 'failed')),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 8. ADMIN [P1]
-- ============================================================================

-- [P1] ADMIN-02
CREATE TABLE reports (
  id           BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  reporter_id  BIGINT NOT NULL REFERENCES users(id),
  target_type  TEXT NOT NULL
               CHECK (target_type IN ('broadcast', 'product', 'chat_message', 'user')),
  target_id    BIGINT NOT NULL,
  reason       TEXT NOT NULL,
  status       TEXT NOT NULL DEFAULT 'open'
               CHECK (status IN ('open', 'resolved', 'dismissed')),
  resolved_by  BIGINT REFERENCES users(id),
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_reports ON reports (status, created_at);

-- ============================================================================
-- 9. SEARCH — 이미지 유사도 검색 (pgvector, FashionCLIP 512d) [P1]
-- ============================================================================

-- [P1] 크롤링한 외부 상품 카탈로그
CREATE TABLE catalog_items (
  id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  source_site   TEXT NOT NULL,             -- 예: fruitsfamily
  source_url    TEXT NOT NULL UNIQUE,      -- 증분 크롤링 중복 방지
  title         TEXT,
  brand         TEXT,
  category      TEXT,
  price         BIGINT,
  image_s3_key  TEXT,
  image_hash    TEXT,                      -- perceptual hash
  status        TEXT NOT NULL DEFAULT 'active'
                CHECK (status IN ('active', 'stale', 'removed')),
  crawled_at    TIMESTAMPTZ,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_catalog_filter ON catalog_items (status, category);

-- [P1] 외부 카탈로그 임베딩 (모델 교체 대비 분리 + model_version 필수)
CREATE TABLE catalog_embeddings (
  item_id        BIGINT PRIMARY KEY REFERENCES catalog_items(id) ON DELETE CASCADE,
  embedding      vector(512) NOT NULL,     -- FashionCLIP, L2 정규화
  model_version  TEXT NOT NULL,            -- 예: fashionclip-v1
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_catalog_emb_hnsw ON catalog_embeddings
  USING hnsw (embedding vector_cosine_ops);

-- [P1] 자사 상품 임베딩 — AI-12 중복 카드 방지 + "비슷한 상품" 추천
CREATE TABLE product_embeddings (
  product_id     BIGINT PRIMARY KEY REFERENCES products(id) ON DELETE CASCADE,
  embedding      vector(512) NOT NULL,
  model_version  TEXT NOT NULL,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ix_product_emb_hnsw ON product_embeddings
  USING hnsw (embedding vector_cosine_ops);

-- ============================================================================
-- 참고 쿼리 모음 (실행 대상 아님 — 주석)
-- ============================================================================
-- [선점 만료 스윕 (10초 주기 잡)]
--   UPDATE reservations SET status='expired'
--   WHERE status='active' AND expires_at < now();
--
-- [이미지 유사 검색]
--   SELECT ci.id, ci.title, 1 - (ce.embedding <=> :q) AS similarity
--   FROM catalog_embeddings ce JOIN catalog_items ci ON ci.id = ce.item_id
--   WHERE ci.status='active' AND ce.model_version=:ver
--   ORDER BY ce.embedding <=> :q LIMIT 20;
--
-- [중복 판매 방어 확인 (동시성 테스트)]
--   같은 product_id로 활성 주문 2건 INSERT 시도 → 두 번째는 반드시
--   uq_orders_active_product 유니크 위반으로 실패해야 함.
