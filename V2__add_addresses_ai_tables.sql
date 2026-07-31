-- Lucky Bikini MySQL schema - V2
-- Target: MySQL 8.0.16+
-- Base: lucky_bikini_mysql.sql (V1)
-- 추가 사유:
--   1) user_addresses            : API 명세의 저장 배송지 CRUD(/api/v1/users/me/addresses)를 뒷받침할 테이블 누락 보완
--   2) product_image_embeddings  : 이미지 유사상품 검색(SRCH) 색인 상태 관리. 실제 벡터는 외부 벡터 스토어 보관
--   3) tryon_jobs                : AI 모델 착샷 생성(AI-12) 비동기 작업 관리. 결과는 product_images(AI_TRYON)로 저장

-- =========================================================
-- 1. 저장 배송지 주소록
--    관련 API : GET/POST/PATCH/DELETE /api/v1/users/me/addresses
--    관련 요구 : ORD-07
--    비고     : 기존 shipping_addresses는 "주문당 1건 스냅샷"이므로 재사용 목적의 주소록과 역할이 다름
-- =========================================================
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
    -- is_default = 1 인 행만 user_id 값을 가지므로, UNIQUE 제약으로 회원당 기본 배송지 1건만 허용됩니다.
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

-- =========================================================
-- 2. 상품 이미지 임베딩 색인 상태
--    관련 API : POST /internal/v1/catalog/items/{itemId}/embed
--               POST /internal/v1/catalog/reindex
--               POST /api/v1/search/image
--               GET  /api/v1/products/{productId}/similar
--    비고     : 임베딩 벡터 본체는 MySQL이 아닌 외부 벡터 스토어에 저장하고, 여기서는 색인 상태만 추적합니다.
-- =========================================================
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
    -- 모델 버전이 바뀌면 신·구 벡터가 공존해야 하므로 (이미지, 모델버전) 조합으로 유일성을 관리합니다.
    UNIQUE KEY uq_product_image_embedding (product_image_id, model_version),
    CONSTRAINT fk_image_embeddings_image FOREIGN KEY (product_image_id) REFERENCES product_images(id),
    CONSTRAINT fk_image_embeddings_product FOREIGN KEY (product_id) REFERENCES products(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =========================================================
-- 3. AI 모델 착샷 생성 작업
--    관련 API : POST /api/v1/products/{productId}/tryon-image
--               GET  /api/v1/products/{productId}/tryon-image/{jobId}
--    관련 요구 : AI-12
--    비고     : 생성에 수 초~수십 초가 걸리므로 비동기 작업으로 처리하고, 결과 이미지는 product_images(AI_TRYON)에 저장합니다.
-- =========================================================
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


-- =========================================================
-- MySQL 8.0.16+ domain checks
-- =========================================================
ALTER TABLE product_image_embeddings
    ADD CONSTRAINT ck_image_embeddings_status
    CHECK (status IN ('PENDING', 'INDEXED', 'FAILED'));

ALTER TABLE tryon_jobs
    ADD CONSTRAINT ck_tryon_jobs_status
    CHECK (status IN ('PROCESSING', 'DONE', 'FAILED'));


-- =========================================================
-- Query-supporting indexes
-- =========================================================
CREATE INDEX ix_user_addresses_user ON user_addresses(user_id, created_at);
CREATE INDEX ix_image_embeddings_status ON product_image_embeddings(status, model_version);
CREATE INDEX ix_image_embeddings_product ON product_image_embeddings(product_id);
CREATE INDEX ix_tryon_jobs_product ON tryon_jobs(product_id, created_at);
