-- =====================================================================
-- Lucky Bikini MySQL schema  V2 (전체)
-- Target      : MySQL 8.0.16+
-- Charset     : utf8mb4 / utf8mb4_0900_ai_ci
-- 기준        : lucky_bikini_mysql.sql(V1) + ERD 수정본(user_addresses, AI 테이블)
-- V1 대비 변경: user_addresses / product_image_embeddings / tryon_jobs 3개 신규
-- 주의        : DATETIME은 UTC 저장 전제. RDS 파라미터 time_zone=UTC 확인 필요.
-- =====================================================================

-- =========================
-- 1. 회원·인증·팔로우
-- =========================

CREATE TABLE users (
    id BIGINT NOT NULL AUTO_INCREMENT,
    account_status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    deleted_at DATETIME(6) NULL,
    PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE user_profiles (
    user_id BIGINT NOT NULL,
    display_name VARCHAR(50) NOT NULL,
    profile_image_url VARCHAR(1000) NULL,
    bio VARCHAR(500) NULL,
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (user_id),
    CONSTRAINT fk_user_profiles_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE auth_identities (
    id BIGINT NOT NULL AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    provider VARCHAR(20) NOT NULL,
    provider_subject VARCHAR(255) NOT NULL,
    password_hash VARCHAR(255) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    last_login_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_auth_identity_provider_subject (provider, provider_subject),
    CONSTRAINT fk_auth_identities_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE user_brand_terms (
    id BIGINT NOT NULL AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    term VARCHAR(100) NOT NULL,
    normalized_term VARCHAR(100) NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_user_brand_term (user_id, normalized_term),
    CONSTRAINT fk_user_brand_terms_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE follows (
    follower_user_id BIGINT NOT NULL,
    following_user_id BIGINT NOT NULL,
    live_notification_enabled TINYINT(1) NOT NULL DEFAULT 1,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (follower_user_id, following_user_id),
    CONSTRAINT fk_follows_follower FOREIGN KEY (follower_user_id) REFERENCES users(id),
    CONSTRAINT fk_follows_following FOREIGN KEY (following_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================
-- 2. 라이브·VOD·AI 추출
-- =========================

CREATE TABLE lives (
    id BIGINT NOT NULL AUTO_INCREMENT,
    host_user_id BIGINT NOT NULL,
    title VARCHAR(150) NOT NULL,
    thumbnail_url VARCHAR(1000) NULL,
    livekit_room_name VARCHAR(255) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'SCHEDULED',
    scheduled_at DATETIME(6) NULL,
    started_at DATETIME(6) NULL,
    ended_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_lives_room_name (livekit_room_name),
    CONSTRAINT fk_lives_host FOREIGN KEY (host_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE vods (
    id BIGINT NOT NULL AUTO_INCREMENT,
    live_id BIGINT NOT NULL,
    egress_job_id VARCHAR(255) NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'REQUESTED',
    visibility_status VARCHAR(20) NOT NULL DEFAULT 'PRIVATE',
    hls_storage_key VARCHAR(1000) NULL,
    mp4_storage_key VARCHAR(1000) NULL,
    duration_ms BIGINT NULL,
    recording_started_at DATETIME(6) NULL,
    recording_ended_at DATETIME(6) NULL,
    failure_reason TEXT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_vods_live (live_id),
    UNIQUE KEY uq_vods_egress_job (egress_job_id),
    CONSTRAINT fk_vods_live FOREIGN KEY (live_id) REFERENCES lives(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ai_extractions (
    id BIGINT NOT NULL AUTO_INCREMENT,
    live_id BIGINT NOT NULL,
    initiated_by_user_id BIGINT NULL,
    approved_by_user_id BIGINT NULL,
    duplicate_of_extraction_id BIGINT NULL,
    trigger_type VARCHAR(20) NOT NULL DEFAULT 'MANUAL',
    status VARCHAR(20) NOT NULL DEFAULT 'DRAFT',
    captured_at DATETIME(6) NULL,
    draft_payload JSON NOT NULL,
    confidence_payload JSON NOT NULL,
    model_version VARCHAR(100) NOT NULL,
    prompt_version VARCHAR(100) NOT NULL,
    similarity_score DECIMAL(6,5) NULL,
    held_at DATETIME(6) NULL,
    approved_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    CONSTRAINT fk_ai_extractions_live FOREIGN KEY (live_id) REFERENCES lives(id),
    CONSTRAINT fk_ai_extractions_initiator FOREIGN KEY (initiated_by_user_id) REFERENCES users(id),
    CONSTRAINT fk_ai_extractions_approver FOREIGN KEY (approved_by_user_id) REFERENCES users(id),
    CONSTRAINT fk_ai_extractions_duplicate FOREIGN KEY (duplicate_of_extraction_id) REFERENCES ai_extractions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ai_extraction_evidences (
    id BIGINT NOT NULL AUTO_INCREMENT,
    ai_extraction_id BIGINT NOT NULL,
    evidence_type VARCHAR(20) NOT NULL,
    transcript_text TEXT NULL,
    storage_key VARCHAR(1000) NULL,
    mime_type VARCHAR(100) NULL,
    frame_timestamp_ms BIGINT NULL,
    retention_until DATETIME(6) NOT NULL,
    deleted_at DATETIME(6) NULL,
    anonymized_metrics JSON NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    CONSTRAINT fk_ai_evidences_extraction FOREIGN KEY (ai_extraction_id) REFERENCES ai_extractions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================
-- 3. 상품·위시리스트·문의
-- =========================

CREATE TABLE products (
    id BIGINT NOT NULL AUTO_INCREMENT,
    seller_user_id BIGINT NOT NULL,
    origin_live_id BIGINT NULL,
    source_ai_extraction_id BIGINT NULL,
    title VARCHAR(200) NOT NULL,
    description TEXT NOT NULL,
    brand_name VARCHAR(100) NULL,
    category VARCHAR(100) NULL,
    color VARCHAR(100) NULL,
    material VARCHAR(200) NULL,
    size_label VARCHAR(100) NULL,
    condition_status VARCHAR(30) NOT NULL,
    defect_description TEXT NULL,
    price DECIMAL(15,2) NOT NULL,
    currency CHAR(3) NOT NULL DEFAULT 'KRW',
    stock_quantity SMALLINT NOT NULL DEFAULT 1,
    visibility_status VARCHAR(20) NOT NULL DEFAULT 'DRAFT',
    sale_status VARCHAR(20) NOT NULL DEFAULT 'AVAILABLE',
    ai_generated TINYINT(1) NOT NULL DEFAULT 0,
    published_at DATETIME(6) NULL,
    deleted_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_products_source_ai_extraction (source_ai_extraction_id),
    CONSTRAINT fk_products_seller FOREIGN KEY (seller_user_id) REFERENCES users(id),
    CONSTRAINT fk_products_origin_live FOREIGN KEY (origin_live_id) REFERENCES lives(id),
    CONSTRAINT fk_products_ai_extraction FOREIGN KEY (source_ai_extraction_id) REFERENCES ai_extractions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE product_images (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    source_evidence_id BIGINT NULL,
    image_type VARCHAR(20) NOT NULL DEFAULT 'UPLOADED',
    storage_key VARCHAR(1000) NOT NULL,
    display_order SMALLINT NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_product_image_order (product_id, display_order),
    CONSTRAINT fk_product_images_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_product_images_evidence FOREIGN KEY (source_evidence_id) REFERENCES ai_extraction_evidences(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE product_revisions (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    edited_by_user_id BIGINT NULL,
    revision_no INT NOT NULL,
    revision_source VARCHAR(20) NOT NULL,
    snapshot_payload JSON NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_product_revision_no (product_id, revision_no),
    CONSTRAINT fk_product_revisions_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_product_revisions_editor FOREIGN KEY (edited_by_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE product_live_segments (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    live_id BIGINT NOT NULL,
    vod_id BIGINT NULL,
    introduced_at DATETIME(6) NOT NULL,
    start_offset_ms BIGINT NOT NULL,
    end_offset_ms BIGINT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_product_live_segment_product (product_id),
    UNIQUE KEY uq_product_live_segment_pair (live_id, product_id),
    CONSTRAINT fk_product_live_segments_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_product_live_segments_live FOREIGN KEY (live_id) REFERENCES lives(id),
    CONSTRAINT fk_product_live_segments_vod FOREIGN KEY (vod_id) REFERENCES vods(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wishlists (
    user_id BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (user_id, product_id),
    CONSTRAINT fk_wishlists_user FOREIGN KEY (user_id) REFERENCES users(id),
    CONSTRAINT fk_wishlists_product FOREIGN KEY (product_id) REFERENCES products(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE product_inquiries (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    author_user_id BIGINT NOT NULL,
    parent_inquiry_id BIGINT NULL,
    body TEXT NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'VISIBLE',
    hidden_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    CONSTRAINT fk_product_inquiries_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_product_inquiries_author FOREIGN KEY (author_user_id) REFERENCES users(id),
    CONSTRAINT fk_product_inquiries_parent FOREIGN KEY (parent_inquiry_id) REFERENCES product_inquiries(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================
-- 4. 선점·주문·결제·배송
-- =========================

CREATE TABLE orders (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    buyer_user_id BIGINT NOT NULL,
    seller_user_id BIGINT NOT NULL,
    status VARCHAR(30) NOT NULL DEFAULT 'RESERVED',
    product_title_snapshot VARCHAR(200) NOT NULL,
    product_image_snapshot VARCHAR(1000) NULL,
    amount DECIMAL(15,2) NOT NULL,
    shipping_fee DECIMAL(15,2) NOT NULL DEFAULT 0,
    currency CHAR(3) NOT NULL DEFAULT 'KRW',
    reserved_at DATETIME(6) NOT NULL,
    paid_at DATETIME(6) NULL,
    received_at DATETIME(6) NULL,
    completed_at DATETIME(6) NULL,
    cancelled_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    CONSTRAINT fk_orders_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_orders_buyer FOREIGN KEY (buyer_user_id) REFERENCES users(id),
    CONSTRAINT fk_orders_seller FOREIGN KEY (seller_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- active_product_id: 선점이 살아있거나(ACTIVE) 판매로 확정된(CONVERTED) 경우에만
-- product_id를 담는 생성 컬럼. UNIQUE 인덱스와 결합해
--   (1) 동시 선점 1건만 허용   → 중복 판매 0건
--   (2) 판매 확정 후 슬롯 영구 점유 → 판매완료 상품 재선점 원천 차단
-- 만료·해제(EXPIRED/RELEASED)는 NULL이 되므로 정상적으로 재선점 가능하다.
CREATE TABLE reservations (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    order_id BIGINT NOT NULL,
    reserved_by_user_id BIGINT NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'ACTIVE',
    expires_at DATETIME(6) NOT NULL,
    released_at DATETIME(6) NULL,
    release_reason VARCHAR(100) NULL,
    active_product_id BIGINT GENERATED ALWAYS AS (
        CASE WHEN status IN ('ACTIVE', 'CONVERTED') THEN product_id ELSE NULL END
    ) STORED,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_reservations_order (order_id),
    UNIQUE KEY uq_reservations_one_active_product (active_product_id),
    CONSTRAINT fk_reservations_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_reservations_order FOREIGN KEY (order_id) REFERENCES orders(id),
    CONSTRAINT fk_reservations_user FOREIGN KEY (reserved_by_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE order_status_histories (
    id BIGINT NOT NULL AUTO_INCREMENT,
    order_id BIGINT NOT NULL,
    changed_by_user_id BIGINT NULL,
    from_status VARCHAR(30) NULL,
    to_status VARCHAR(30) NOT NULL,
    reason VARCHAR(500) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    CONSTRAINT fk_order_histories_order FOREIGN KEY (order_id) REFERENCES orders(id),
    CONSTRAINT fk_order_histories_user FOREIGN KEY (changed_by_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE payment_attempts (
    id BIGINT NOT NULL AUTO_INCREMENT,
    order_id BIGINT NOT NULL,
    provider VARCHAR(30) NOT NULL,
    provider_payment_key VARCHAR(255) NULL,
    idempotency_key VARCHAR(255) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'READY',
    requested_amount DECIMAL(15,2) NOT NULL,
    failure_code VARCHAR(100) NULL,
    failure_message VARCHAR(500) NULL,
    raw_response JSON NULL,
    requested_at DATETIME(6) NOT NULL,
    approved_at DATETIME(6) NULL,
    failed_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_payment_provider_key (provider, provider_payment_key),
    UNIQUE KEY uq_payment_idempotency (idempotency_key),
    CONSTRAINT fk_payment_attempts_order FOREIGN KEY (order_id) REFERENCES orders(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE shipping_addresses (
    order_id BIGINT NOT NULL,
    recipient_name VARCHAR(100) NOT NULL,
    phone VARCHAR(30) NOT NULL,
    postal_code VARCHAR(20) NOT NULL,
    address_line1 VARCHAR(255) NOT NULL,
    address_line2 VARCHAR(255) NULL,
    delivery_memo VARCHAR(500) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (order_id),
    CONSTRAINT fk_shipping_addresses_order FOREIGN KEY (order_id) REFERENCES orders(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE shipments (
    id BIGINT NOT NULL AUTO_INCREMENT,
    order_id BIGINT NOT NULL,
    confirmed_by_user_id BIGINT NOT NULL,
    carrier_code VARCHAR(50) NULL,
    tracking_number VARCHAR(100) NULL,
    shipped_at DATETIME(6) NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_shipments_order (order_id),
    CONSTRAINT fk_shipments_order FOREIGN KEY (order_id) REFERENCES orders(id),
    CONSTRAINT fk_shipments_confirmer FOREIGN KEY (confirmed_by_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- [V2 신규] 사용자가 재사용할 배송지 주소록. shipping_addresses(주문 스냅샷)와 별개.
-- default_user_id: is_default=1일 때만 user_id를 담는 생성 컬럼 → 회원당 기본 배송지 1건 보장.
CREATE TABLE user_addresses (
    id BIGINT NOT NULL AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    alias VARCHAR(50) NULL,
    recipient_name VARCHAR(100) NOT NULL,
    phone VARCHAR(30) NOT NULL,
    postal_code VARCHAR(20) NOT NULL,
    address_line1 VARCHAR(255) NOT NULL,
    address_line2 VARCHAR(255) NULL,
    delivery_memo VARCHAR(500) NULL,
    is_default TINYINT(1) NOT NULL DEFAULT 0,
    default_user_id BIGINT GENERATED ALWAYS AS (
        CASE WHEN is_default = 1 THEN user_id ELSE NULL END
    ) STORED,
    deleted_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_user_addresses_one_default (default_user_id),
    CONSTRAINT fk_user_addresses_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================
-- 5. 거래 채팅·라이브 채팅
-- =========================

CREATE TABLE conversations (
    id BIGINT NOT NULL AUTO_INCREMENT,
    conversation_type VARCHAR(20) NOT NULL,
    order_id BIGINT NULL,
    product_id BIGINT NULL,
    created_by_user_id BIGINT NOT NULL,
    delete_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_conversations_order (order_id),
    CONSTRAINT fk_conversations_order FOREIGN KEY (order_id) REFERENCES orders(id),
    CONSTRAINT fk_conversations_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_conversations_creator FOREIGN KEY (created_by_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE conversation_participants (
    conversation_id BIGINT NOT NULL,
    user_id BIGINT NOT NULL,
    joined_at DATETIME(6) NOT NULL,
    PRIMARY KEY (conversation_id, user_id),
    CONSTRAINT fk_conversation_participants_conversation FOREIGN KEY (conversation_id) REFERENCES conversations(id),
    CONSTRAINT fk_conversation_participants_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE messages (
    id BIGINT NOT NULL AUTO_INCREMENT,
    conversation_id BIGINT NOT NULL,
    sender_user_id BIGINT NULL,
    message_type VARCHAR(20) NOT NULL DEFAULT 'USER',
    body TEXT NULL,
    attachment_storage_key VARCHAR(1000) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    body_deleted_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    CONSTRAINT fk_messages_conversation FOREIGN KEY (conversation_id) REFERENCES conversations(id),
    CONSTRAINT fk_messages_sender FOREIGN KEY (sender_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE live_chat_messages (
    id BIGINT NOT NULL AUTO_INCREMENT,
    live_id BIGINT NOT NULL,
    sender_user_id BIGINT NULL,
    related_product_id BIGINT NULL,
    related_order_id BIGINT NULL,
    message_type VARCHAR(20) NOT NULL DEFAULT 'USER',
    body TEXT NOT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    body_deleted_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    CONSTRAINT fk_live_chat_messages_live FOREIGN KEY (live_id) REFERENCES lives(id),
    CONSTRAINT fk_live_chat_messages_sender FOREIGN KEY (sender_user_id) REFERENCES users(id),
    CONSTRAINT fk_live_chat_messages_product FOREIGN KEY (related_product_id) REFERENCES products(id),
    CONSTRAINT fk_live_chat_messages_order FOREIGN KEY (related_order_id) REFERENCES orders(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================
-- 6. 리뷰·알림·검색·Webhook
-- =========================

CREATE TABLE reviews (
    id BIGINT NOT NULL AUTO_INCREMENT,
    order_id BIGINT NOT NULL,
    author_user_id BIGINT NOT NULL,
    target_user_id BIGINT NOT NULL,
    rating SMALLINT NOT NULL,
    body TEXT NOT NULL,
    visibility_status VARCHAR(20) NOT NULL DEFAULT 'VISIBLE',
    hidden_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_reviews_order (order_id),
    CONSTRAINT fk_reviews_order FOREIGN KEY (order_id) REFERENCES orders(id),
    CONSTRAINT fk_reviews_author FOREIGN KEY (author_user_id) REFERENCES users(id),
    CONSTRAINT fk_reviews_target FOREIGN KEY (target_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE review_reports (
    id BIGINT NOT NULL AUTO_INCREMENT,
    review_id BIGINT NOT NULL,
    reporter_user_id BIGINT NOT NULL,
    processed_by_user_id BIGINT NULL,
    reason VARCHAR(100) NOT NULL,
    detail TEXT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'REPORTED',
    action_note TEXT NULL,
    reported_at DATETIME(6) NOT NULL,
    processed_at DATETIME(6) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_review_reporter (review_id, reporter_user_id),
    CONSTRAINT fk_review_reports_review FOREIGN KEY (review_id) REFERENCES reviews(id),
    CONSTRAINT fk_review_reports_reporter FOREIGN KEY (reporter_user_id) REFERENCES users(id),
    CONSTRAINT fk_review_reports_processor FOREIGN KEY (processed_by_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE notifications (
    id BIGINT NOT NULL AUTO_INCREMENT,
    recipient_user_id BIGINT NOT NULL,
    notification_type VARCHAR(40) NOT NULL,
    title VARCHAR(200) NOT NULL,
    body VARCHAR(1000) NOT NULL,
    target_type VARCHAR(40) NULL,
    target_id BIGINT NULL,
    dedupe_key VARCHAR(255) NOT NULL,
    sent_at DATETIME(6) NOT NULL,
    read_at DATETIME(6) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_notification_dedupe (recipient_user_id, dedupe_key),
    CONSTRAINT fk_notifications_recipient FOREIGN KEY (recipient_user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE recent_searches (
    id BIGINT NOT NULL AUTO_INCREMENT,
    user_id BIGINT NOT NULL,
    query_text VARCHAR(255) NOT NULL,
    searched_at DATETIME(6) NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT fk_recent_searches_user FOREIGN KEY (user_id) REFERENCES users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE webhook_events (
    id BIGINT NOT NULL AUTO_INCREMENT,
    order_id BIGINT NULL,
    payment_attempt_id BIGINT NULL,
    vod_id BIGINT NULL,
    provider VARCHAR(30) NOT NULL,
    external_event_id VARCHAR(255) NOT NULL,
    event_type VARCHAR(100) NOT NULL,
    processing_status VARCHAR(20) NOT NULL DEFAULT 'RECEIVED',
    payload JSON NOT NULL,
    received_at DATETIME(6) NOT NULL,
    processed_at DATETIME(6) NULL,
    error_message TEXT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_webhook_external_event (provider, external_event_id),
    CONSTRAINT fk_webhook_events_order FOREIGN KEY (order_id) REFERENCES orders(id),
    CONSTRAINT fk_webhook_events_payment FOREIGN KEY (payment_attempt_id) REFERENCES payment_attempts(id),
    CONSTRAINT fk_webhook_events_vod FOREIGN KEY (vod_id) REFERENCES vods(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================
-- 7. AI 이미지검색·가상피팅  [V2 신규]
-- =========================

-- 상품 이미지의 벡터 색인 상태. 임베딩 벡터 본체는 외부 벡터 스토어에 저장하고
-- MySQL은 "어떤 이미지가 어떤 모델 버전으로 색인됐는지"만 관리한다.
CREATE TABLE product_image_embeddings (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_image_id BIGINT NOT NULL,
    product_id BIGINT NOT NULL,
    model_version VARCHAR(100) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'PENDING',
    vector_ref VARCHAR(100) NULL,
    indexed_at DATETIME(6) NULL,
    failure_reason TEXT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    UNIQUE KEY uq_product_image_embedding (product_image_id, model_version),
    CONSTRAINT fk_image_embeddings_image FOREIGN KEY (product_image_id) REFERENCES product_images(id),
    CONSTRAINT fk_image_embeddings_product FOREIGN KEY (product_id) REFERENCES products(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- 상품 옷 이미지 + 가상 모델 템플릿으로 AI 착용샷을 생성하는 비동기 작업.
-- 생성 결과 이미지는 product_images(image_type='AI_TRYON')로 저장하고 result_image_id로 연결한다.
CREATE TABLE tryon_jobs (
    id BIGINT NOT NULL AUTO_INCREMENT,
    product_id BIGINT NOT NULL,
    requested_by_user_id BIGINT NULL,
    source_image_id BIGINT NULL,
    base_model_code VARCHAR(50) NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'PROCESSING',
    result_image_id BIGINT NULL,
    model_version VARCHAR(100) NULL,
    failure_reason TEXT NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    PRIMARY KEY (id),
    CONSTRAINT fk_tryon_jobs_product FOREIGN KEY (product_id) REFERENCES products(id),
    CONSTRAINT fk_tryon_jobs_user FOREIGN KEY (requested_by_user_id) REFERENCES users(id),
    CONSTRAINT fk_tryon_jobs_source_image FOREIGN KEY (source_image_id) REFERENCES product_images(id),
    CONSTRAINT fk_tryon_jobs_result_image FOREIGN KEY (result_image_id) REFERENCES product_images(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;


-- =====================================================================
-- MySQL 8.0.16+ 도메인 CHECK 제약
-- =====================================================================

ALTER TABLE users
    ADD CONSTRAINT ck_users_account_status
    CHECK (account_status IN ('ACTIVE', 'SUSPENDED', 'WITHDRAWN'));

ALTER TABLE auth_identities
    ADD CONSTRAINT ck_auth_identities_provider
    CHECK (provider IN ('EMAIL', 'KAKAO', 'GOOGLE'));

ALTER TABLE follows
    ADD CONSTRAINT ck_follows_not_self
    CHECK (follower_user_id <> following_user_id);

ALTER TABLE lives
    ADD CONSTRAINT ck_lives_status
    CHECK (status IN ('SCHEDULED', 'LIVE', 'ENDED', 'CANCELLED')),
    ADD CONSTRAINT ck_lives_time_order
    CHECK (ended_at IS NULL OR started_at IS NULL OR ended_at >= started_at);

ALTER TABLE vods
    ADD CONSTRAINT ck_vods_status
    CHECK (status IN ('REQUESTED', 'RECORDING', 'PROCESSING', 'READY', 'FAILED')),
    ADD CONSTRAINT ck_vods_visibility
    CHECK (visibility_status IN ('PRIVATE', 'PUBLIC', 'HIDDEN')),
    ADD CONSTRAINT ck_vods_duration
    CHECK (duration_ms IS NULL OR duration_ms >= 0);

ALTER TABLE ai_extractions
    ADD CONSTRAINT ck_ai_extractions_trigger
    CHECK (trigger_type IN ('MANUAL', 'AUTO', 'SPEECH', 'GESTURE')),
    ADD CONSTRAINT ck_ai_extractions_status
    CHECK (status IN ('PROPOSED', 'HELD', 'DRAFT', 'APPROVED', 'REJECTED', 'DUPLICATE')),
    ADD CONSTRAINT ck_ai_extractions_similarity
    CHECK (similarity_score IS NULL OR (similarity_score >= 0 AND similarity_score <= 1));

ALTER TABLE ai_extraction_evidences
    ADD CONSTRAINT ck_ai_evidences_type
    CHECK (evidence_type IN ('STT', 'AUDIO', 'KEYFRAME', 'RAW_INPUT')),
    ADD CONSTRAINT ck_ai_evidences_frame_time
    CHECK (frame_timestamp_ms IS NULL OR frame_timestamp_ms >= 0);

ALTER TABLE products
    ADD CONSTRAINT ck_products_price
    CHECK (price >= 0),
    ADD CONSTRAINT ck_products_single_stock
    CHECK (stock_quantity = 1),
    ADD CONSTRAINT ck_products_visibility
    CHECK (visibility_status IN ('DRAFT', 'PRIVATE', 'PUBLISHED', 'HIDDEN', 'DELETED')),
    ADD CONSTRAINT ck_products_sale_status
    CHECK (sale_status IN ('AVAILABLE', 'RESERVED', 'SOLD', 'CANCELLED'));

ALTER TABLE product_images
    ADD CONSTRAINT ck_product_images_type
    CHECK (image_type IN ('UPLOADED', 'KEYFRAME', 'AI_TRYON')),
    ADD CONSTRAINT ck_product_images_order
    CHECK (display_order BETWEEN 1 AND 10);

ALTER TABLE product_revisions
    ADD CONSTRAINT ck_product_revisions_source
    CHECK (revision_source IN ('AI', 'USER', 'SYSTEM'));

ALTER TABLE product_live_segments
    ADD CONSTRAINT ck_product_live_segments_offset
    CHECK (
        start_offset_ms >= 0
        AND (end_offset_ms IS NULL OR end_offset_ms >= start_offset_ms)
    );

ALTER TABLE product_inquiries
    ADD CONSTRAINT ck_product_inquiries_status
    CHECK (status IN ('VISIBLE', 'HIDDEN'));

ALTER TABLE orders
    ADD CONSTRAINT ck_orders_participants
    CHECK (buyer_user_id <> seller_user_id),
    ADD CONSTRAINT ck_orders_amounts
    CHECK (amount >= 0 AND shipping_fee >= 0),
    ADD CONSTRAINT ck_orders_status
    CHECK (status IN (
        'RESERVED', 'PAYMENT_PENDING', 'PAID', 'DELIVERY_COORDINATING',
        'SHIPPED', 'RECEIVED', 'COMPLETED', 'CANCELLED',
        'REFUNDED', 'DISPUTED'
    ));

ALTER TABLE reservations
    ADD CONSTRAINT ck_reservations_status
    CHECK (status IN ('ACTIVE', 'CONVERTED', 'EXPIRED', 'RELEASED')),
    ADD CONSTRAINT ck_reservations_expiry
    CHECK (expires_at > created_at);

ALTER TABLE payment_attempts
    ADD CONSTRAINT ck_payment_attempts_status
    CHECK (status IN ('READY', 'PENDING', 'SUCCEEDED', 'FAILED', 'CANCELLED')),
    ADD CONSTRAINT ck_payment_attempts_amount
    CHECK (requested_amount >= 0);

-- [V2 신규] 저장 배송지 기본값 플래그 검증
ALTER TABLE user_addresses
    ADD CONSTRAINT ck_user_addresses_is_default
    CHECK (is_default IN (0, 1));

ALTER TABLE conversations
    ADD CONSTRAINT ck_conversations_type
    CHECK (conversation_type IN ('DIRECT', 'ORDER')),
    ADD CONSTRAINT ck_conversations_context
    CHECK (
        (conversation_type = 'ORDER' AND order_id IS NOT NULL)
        OR (conversation_type = 'DIRECT' AND order_id IS NULL)
    );

ALTER TABLE messages
    ADD CONSTRAINT fk_messages_sender_participant
    FOREIGN KEY (conversation_id, sender_user_id)
    REFERENCES conversation_participants(conversation_id, user_id),
    ADD CONSTRAINT ck_messages_type
    CHECK (message_type IN ('USER', 'SYSTEM', 'IMAGE')),
    ADD CONSTRAINT ck_messages_content
    CHECK (
        body IS NOT NULL
        OR attachment_storage_key IS NOT NULL
        OR body_deleted_at IS NOT NULL
    );

ALTER TABLE live_chat_messages
    ADD CONSTRAINT ck_live_chat_messages_type
    CHECK (message_type IN ('USER', 'SYSTEM')),
    ADD CONSTRAINT ck_live_chat_messages_sender
    CHECK (message_type = 'SYSTEM' OR sender_user_id IS NOT NULL);

ALTER TABLE reviews
    ADD CONSTRAINT ck_reviews_rating
    CHECK (rating BETWEEN 1 AND 5),
    ADD CONSTRAINT ck_reviews_visibility
    CHECK (visibility_status IN ('VISIBLE', 'HIDDEN'));

ALTER TABLE review_reports
    ADD CONSTRAINT ck_review_reports_status
    CHECK (status IN ('REPORTED', 'REVIEWING', 'ACCEPTED', 'REJECTED'));

ALTER TABLE webhook_events
    ADD CONSTRAINT ck_webhook_events_status
    CHECK (processing_status IN ('RECEIVED', 'PROCESSING', 'PROCESSED', 'FAILED'));

-- [V2 신규] AI 이미지검색·가상피팅 상태값 제약
ALTER TABLE product_image_embeddings
    ADD CONSTRAINT ck_image_embeddings_status
    CHECK (status IN ('PENDING', 'INDEXED', 'FAILED'));

ALTER TABLE tryon_jobs
    ADD CONSTRAINT ck_tryon_jobs_status
    CHECK (status IN ('PROCESSING', 'DONE', 'FAILED'));


-- =====================================================================
-- 조회 성능 인덱스
-- =====================================================================

CREATE INDEX ix_auth_identities_user ON auth_identities(user_id);
CREATE INDEX ix_lives_host_status ON lives(host_user_id, status);
CREATE INDEX ix_lives_status_schedule ON lives(status, scheduled_at);
CREATE INDEX ix_products_seller_visibility ON products(seller_user_id, visibility_status);
CREATE INDEX ix_products_origin_live ON products(origin_live_id);
CREATE INDEX ix_products_search_fields ON products(brand_name, category, condition_status);
CREATE INDEX ix_product_images_product ON product_images(product_id);
CREATE INDEX ix_ai_extractions_live_created ON ai_extractions(live_id, created_at);
CREATE INDEX ix_ai_evidences_retention ON ai_extraction_evidences(deleted_at, retention_until);
CREATE INDEX ix_orders_buyer_created ON orders(buyer_user_id, created_at);
CREATE INDEX ix_orders_seller_created ON orders(seller_user_id, created_at);
CREATE INDEX ix_orders_product ON orders(product_id);
CREATE INDEX ix_order_histories_order_created ON order_status_histories(order_id, created_at);
CREATE INDEX ix_payment_attempts_order ON payment_attempts(order_id);
CREATE INDEX ix_messages_conversation_created ON messages(conversation_id, created_at);
CREATE INDEX ix_live_chat_live_created ON live_chat_messages(live_id, created_at);
CREATE INDEX ix_reviews_target_created ON reviews(target_user_id, created_at);
CREATE INDEX ix_notifications_recipient_created ON notifications(recipient_user_id, created_at);
CREATE INDEX ix_recent_searches_user_time ON recent_searches(user_id, searched_at);
CREATE INDEX ix_webhook_events_status_received ON webhook_events(processing_status, received_at);

-- [V2 신규] 저장 배송지 · AI 이미지검색 · 가상피팅 인덱스
CREATE INDEX ix_user_addresses_user ON user_addresses(user_id, created_at);
CREATE INDEX ix_image_embeddings_status ON product_image_embeddings(status, model_version);
CREATE INDEX ix_image_embeddings_product ON product_image_embeddings(product_id);
CREATE INDEX ix_tryon_jobs_product ON tryon_jobs(product_id, created_at);


-- =====================================================================
-- 참고 (스키마 밖에서 처리해야 하는 항목)
-- 1) DATETIME은 UTC 저장 전제 → RDS 파라미터 time_zone='+00:00' 확인
-- 2) 개인정보(recipient_name/phone/address) 앱레벨 암호화 정책 필요
-- 3) 통합검색이 제목·설명 텍스트 검색이면 FULLTEXT 인덱스 검토
--    예: ALTER TABLE products ADD FULLTEXT INDEX ft_products_text (title, description) WITH PARSER ngram;
-- 4) 이미지 임베딩 벡터 본체는 외부 벡터 스토어(Qdrant 등)에 저장
-- =====================================================================
