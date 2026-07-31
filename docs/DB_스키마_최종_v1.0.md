# 빈티지 라이브 쇼핑 플랫폼 — DB 스키마 최종 명세 v1.0

> **기준 문서**: [요구사항_명세서_v0.1.md](요구사항_명세서_v0.1.md)
> **실행 DDL**: [../db/schema.sql](../db/schema.sql) ← 이 문서와 항상 쌍으로 수정할 것
> **작성**: DBA 담당 · 2026-07-15
> **대상 독자**: 백엔드 / AI / 프론트 전체 팀원

---

## 0. 이 문서를 읽는 법

- 모든 테이블에 `[P0]` `[P1]` `[P2]` 우선순위와 **근거 요구사항 ID**(예: ORD-01)를 달아둠.
- **P0 테이블만 만들면 MVP가 돌아간다.** P1/P2 테이블은 스키마만 예약(마이그레이션 충돌 방지).
- 수정하고 싶으면: 이 문서 + `db/schema.sql`을 같이 고치고, §12 변경 이력에 한 줄 추가.

### 변경 이력

| 버전 | 날짜 | 변경 | 작성자 |
|---|---|---|---|
| v1.0 | 2026-07-15 | 명세 v0.1 기반 최초 확정 | DBA |

---

## 1. 확정된 설계 결정 (열린 질문 → 결정)

> 이전 설계 문서(DBA_설계_총정리.md)의 열린 질문 9개를 아래처럼 **확정**한다.
> 바꾸려면 팀 합의 후 이 표를 수정.

| # | 질문 | ✅ 결정 | 이유 |
|---|---|---|---|
| 1 | PK 타입 | **내부 `BIGINT IDENTITY` + 외부노출 엔티티만 `public_id UUID`** (broadcasts·products·orders) | 조인 성능은 bigint, URL/API 노출은 추측 불가능한 uuid |
| 2 | enum 처리 | **TEXT + CHECK 제약** (Postgres ENUM 타입 사용 안 함) | 값 추가 시 마이그레이션 부담 없음. 팀이 수정 쉬움 |
| 3 | 상품 attributes | **JSONB** (`attributes` 컬럼) | AI 추출 필드가 유동적. 검색 필요 필드만 컬럼 승격 |
| 4 | STT 영속화 윈도우 | **트리거 시점 기준 직전 60초** (조정 가능 상수) | Redis 롤링 버퍼 60초와 일치 |
| 5 | 벡터 저장소 | **pgvector** (별도 벡터DB 없음) | 인프라 추가 0. 규모(수만 건)에 충분 |
| 6 | 임베딩 모델 | **FashionCLIP, 512차원, L2 정규화 + cosine** | 검증 완료(자체 데모). 색인·쿼리 동일 모델 필수 |
| 7 | 크롤링 카탈로그 vs 플랫폼 상품 | **테이블 분리** — `catalog_items`(외부) / `products`(자사) + 임베딩도 각각 | 출처·라이프사이클·저작권 처리 다름 |
| 8 | 쿼리 이미지 임베딩 서빙 | **AI팀의 FastAPI 모델 서버 공유** (색인 배치는 DBA) | 이미 구축한 FashionCLIP 서비스 재사용 |
| 9 | 장바구니 | **장바구니 없음. 위시리스트(P0)** + 배송비 무료 | 명세 §7 확정사항 |

### 명세 취소선(제거) 항목 반영

> 명세 v0.1의 ~~취소선~~ = **제거된 요구사항**. 스키마 영향은 아래와 같이 처리.

| 요구사항 | 처리 | 스키마 영향 |
|---|---|---|
| ~~AUTH-02 역할 구분(RBAC)~~ | **전체 RBAC 시스템 제거.** `users.role` 단일 컬럼만 유지(seller/buyer/admin 최소 구분은 구조상 필수) | `users.role` 유지, 권한 테이블 없음 |
| ~~VIEW-05 비로그인 시청~~ | **제거 → 시청도 로그인 필요.** 익명 시청 안 함 | 없음(앱 레벨 인증 게이트) |
| ~~AI-10 판매자 승인(버튼)~~ | **제거 — AI-08(판매자 승인 UI)과 중복.** 승인 흐름은 `ai_extractions.status`로 단일화 | 없음(AI-08로 통합) |
| ~~AI-04 버튼 클릭 트리거~~ | 버튼 방식만 제거, **음성 트리거로 대체**(기능 자체는 유지) | `ai_extractions.trigger_type='voice'` |

---

## 2. 저장소 역할 분담 (아키텍처)

```
┌─────────────────────────────────────────────────────────────┐
│ PostgreSQL 16 + pgvector  ...... "진실의 원천"                │
│   유저·방송·상품·주문·결제·채팅이력·AI추출·임베딩              │
├─────────────────────────────────────────────────────────────┤
│ Redis  ...... "핫패스" (휘발 가능, DB로 복구 가능해야 함)      │
│   선점 락 · STT 롤링버퍼(60s) · 시청자수 · Pub/Sub            │
├─────────────────────────────────────────────────────────────┤
│ S3 (오브젝트 스토리지)  ...... 대용량 바이너리                 │
│   상품 이미지 · 키프레임 · 썸네일 · 녹화영상 (DB엔 key만)      │
└─────────────────────────────────────────────────────────────┘
```

**철칙**
1. 돈은 `BIGINT`(원 단위), 시각은 `TIMESTAMPTZ`(UTC). float 금액·로컬시간 금지.
2. 이미지·영상 바이너리는 DB에 넣지 않는다. `*_s3_key TEXT`만.
3. `status` 컬럼은 현재 스냅샷, **전이는 이력 테이블**에 남긴다(분쟁 대응, ADMIN-04).
4. **중복 판매 0건(NFR-05)의 최종 보증은 Redis가 아니라 DB 제약조건**이다.

---

## 3. ERD

> **✏️ 편집 가능한 ERD 파일**: [../db/erd.dbml](../db/erd.dbml)
>
> **이 ERD를 수정하는 3가지 방법 (팀원 누구나)**
> | 방법 | 도구 | 특징 |
> |---|---|---|
> | ① **DBML 편집(권장)** | [dbdiagram.io](https://dbdiagram.io) 에 `db/erd.dbml` 붙여넣기 | 드래그로 배치, 실시간 렌더, PNG/PDF/SQL export |
> | ② **Mermaid 편집** | 아래 코드 블록을 텍스트로 수정 | GitHub·Notion·VS Code에서 바로 렌더 |
> | ③ **SQL 직접** | [../db/schema.sql](../db/schema.sql) 수정 | 실제 DB 반영본 |
>
> ⚠️ 셋 중 하나를 고치면 **나머지 둘과 이 문서 §5도 같이 맞춰주세요** (§12 규칙).

### 3-1. 관계도 (전체, Mermaid)

```mermaid
erDiagram
    users ||--o{ broadcasts : "판매자가 개설"
    users ||--o| seller_profiles : "입점(P1)"
    users ||--o{ products : "판매"
    users ||--o{ orders : "구매"
    users ||--o{ reservations : "선점"
    users ||--o{ wishlists : "찜"
    users ||--o{ chat_messages : "작성"
    broadcasts ||--o{ products : "방송중 등록(nullable)"
    broadcasts ||--o{ chat_messages : ""
    broadcasts ||--o{ stt_transcripts : ""
    broadcasts ||--o{ ai_extractions : ""
    broadcasts ||--o{ recordings : "녹화(P1)"
    products ||--o{ product_images : ""
    products ||--o{ product_status_history : "상태이력"
    products ||--o| ai_extractions : "초안 출처"
    products ||--o{ reservations : ""
    products ||--o| orders : "활성주문 최대1★"
    products ||--o{ wishlists : ""
    products ||--o| product_embeddings : "FashionCLIP(P1)"
    ai_extractions ||--o| stt_transcripts : "근거 발화"
    reservations ||--o| orders : "전환"
    orders ||--o{ payment_events : "웹훅 멱등"
    orders ||--o| shipments : "배송(P1)"
    orders ||--o| settlements : "정산(P1)"
    catalog_items ||--o| catalog_embeddings : "외부 카탈로그(P1)"

    users {
        bigint id PK
        text role "buyer/seller/admin"
        text status
    }
    broadcasts {
        bigint id PK
        uuid public_id
        text status "scheduled/live/ended"
    }
    products {
        bigint id PK
        bigint broadcast_id FK "nullable"
        bigint price
        text status "draft/on_sale/reserved/sold/canceled"
        boolean ai_assisted
    }
    ai_extractions {
        bigint id PK
        jsonb draft_json "AI팀 계약 §9"
        jsonb final_json
        text status "pending/approved/rejected/expired"
    }
    reservations {
        bigint id PK
        bigint product_id FK "UNIQUE WHERE active★"
        timestamptz expires_at "생성+3분"
    }
    orders {
        bigint id PK
        bigint product_id FK "UNIQUE WHERE 활성★★"
        bigint amount
        text status
    }
    payment_events {
        bigint id PK
        text idempotency_key "UNIQUE★"
    }
```

> ★ = 중복 판매 0건(NFR-05)을 보증하는 부분 유니크 제약. 상세는 §7.

### 3-2. 도메인 구성 (9개 그룹 · 21개 테이블)

| 그룹 | 테이블 | P0 |
|---|---|---|
| **AUTH** | users, seller_profiles(P1) | users |
| **LIVE** | broadcasts, recordings(P1) | broadcasts |
| **PROD** | products, product_images, product_status_history | 전부 |
| **CHAT** | chat_messages, banned_words(P1) | chat_messages |
| **AI** | stt_transcripts, ai_extractions | 전부 |
| **ORD** | wishlists, reservations, orders, payment_events, shipments(P1), settlements(P1) | 앞 4개 |
| **ADMIN** | reports(P1) | - |
| **SEARCH** | catalog_items, catalog_embeddings, product_embeddings (전부 P1) | - |

---

## 4. 공통 규약

| 항목 | 규약 |
|---|---|
| 테이블/컬럼명 | `snake_case`, 복수형 테이블명 |
| PK | `id BIGINT GENERATED ALWAYS AS IDENTITY` |
| 외부 노출 ID | `public_id UUID DEFAULT gen_random_uuid()` (broadcasts, products, orders만) |
| 시각 | `TIMESTAMPTZ`, 모든 테이블에 `created_at` 기본, 변경되는 테이블엔 `updated_at` |
| 금액 | `BIGINT` (원). 예: 220000 = 22만원 |
| 상태값 | `TEXT` + `CHECK` 제약 (§6 상태 머신 참조) |
| 소프트 삭제 | 법적 보존 필요 테이블만 `deleted_at TIMESTAMPTZ` (물리 삭제 금지) |
| FK | 명시적 `REFERENCES` + 인덱스. CASCADE는 이미지 등 종속 데이터만 |

---

## 5. 테이블 상세

### 5-1. AUTH — 계정/인증

#### `users` [P0] (AUTH-01)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| email | TEXT | UNIQUE, NULL 허용 | 소셜 전용 가입 시 없을 수 있음 |
| password_hash | TEXT | NULL 허용 | 이메일 가입만 사용. **bcrypt/argon2** |
| provider | TEXT | CHECK: `email/kakao/google` | 가입 경로 |
| provider_uid | TEXT | | 소셜 고유 ID. `(provider, provider_uid)` UNIQUE |
| nickname | TEXT | NOT NULL | 채팅 표시명 |
| role | TEXT | CHECK: `buyer/seller/admin`, DEFAULT `buyer` | 최소 역할 구분 (AUTH-02 RBAC은 제거 — §1 참조) |
| phone | TEXT | NULL | 본인인증(P1, AUTH-05) 후 저장. **암호화 대상** |
| phone_verified_at | TIMESTAMPTZ | NULL | |
| status | TEXT | CHECK: `active/suspended/withdrawn` | 관리자 정지(ADMIN-03) 대비 |
| created_at / updated_at | TIMESTAMPTZ | | |

- 인덱스: `UNIQUE(email)`, `UNIQUE(provider, provider_uid)`
- **AUTH-02(전체 RBAC)는 제거됨.** `role` 단일 컬럼으로 최소 구분만. 판매자 겸 구매자 등 다중 역할이 필요해지면 그때 role 테이블 분리 검토.

#### `seller_profiles` [P1] (AUTH-03, AUTH-04)

| 컬럼 | 타입 | 설명 |
|---|---|---|
| user_id | BIGINT PK FK→users | 1:1 |
| business_reg_no | TEXT | 사업자등록번호 — **암호화** |
| mail_order_no | TEXT | 통신판매업 신고번호 |
| bank_code / account_no / account_holder | TEXT | 정산 계좌 — **암호화** |
| approval_status | TEXT | `pending/approved/rejected/suspended` |
| approved_at / approved_by | TIMESTAMPTZ / BIGINT | 관리자 승인 기록 |

---

### 5-2. LIVE — 방송

#### `broadcasts` [P0] (LIVE-02, LIVE-04, VIEW-03)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| public_id | UUID | UNIQUE | URL·LiveKit 룸명에 사용 |
| seller_id | BIGINT | FK→users, NOT NULL | |
| title | TEXT | NOT NULL | |
| thumbnail_s3_key | TEXT | | |
| status | TEXT | CHECK: `scheduled/live/ended` | LIVE-04 상태 전이 |
| scheduled_at | TIMESTAMPTZ | | 예정 시각 |
| started_at / ended_at | TIMESTAMPTZ | | 실제 시작/종료 |
| livekit_room | TEXT | UNIQUE | LiveKit Room 이름 |
| peak_viewers | INT | DEFAULT 0 | 방송 종료 시 Redis 카운터 체크포인트 |
| created_at / updated_at | TIMESTAMPTZ | | |

- 인덱스: `(status, scheduled_at DESC)` — 방송 목록(VIEW-03)
- 실시간 시청자 수(VIEW-04)는 **Redis** (`viewer:{broadcast_id}`), DB엔 종료 시 peak만.

---

### 5-3. CHAT — 채팅

#### `chat_messages` [P0] (CHAT-01~03)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| broadcast_id | BIGINT | FK→broadcasts, NOT NULL | |
| user_id | BIGINT | FK→users, **NULL 허용** | 시스템 메시지는 NULL |
| type | TEXT | CHECK: `user/system` | CHAT-02 시스템 메시지 |
| content | TEXT | NOT NULL | |
| product_id | BIGINT | FK→products, NULL | "△△를 구매했습니다" 연결용 |
| deleted_at / deleted_by | TIMESTAMPTZ / BIGINT | NULL | P1 모더레이션(CHAT-04). 원문은 보존 |
| created_at | TIMESTAMPTZ | | |

- 인덱스: `(broadcast_id, created_at)` — 이력 조회·분쟁 대응
- 흐름: LiveKit 데이터채널로 실시간 전달 → **백엔드가 비동기 배치 INSERT** (건별 X)

#### `banned_words` [P1] (CHAT-05) — `word TEXT UNIQUE`, `severity`

---

### 5-4. AI — 상품 추출 ⭐ AI팀 협업 인터페이스

#### `stt_transcripts` [P0] (AI-02, AI-04)

> **트리거 순간에만 1회 저장.** 실시간 청크는 Redis 롤링 버퍼(60초)가 담당 — DB에 청크 INSERT 금지.

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| broadcast_id | BIGINT | FK, NOT NULL | |
| text | TEXT | NOT NULL | 트리거 직전 60초 발화 병합본 |
| window_started_at / window_ended_at | TIMESTAMPTZ | | 발화 구간 |
| offset_ms_start / offset_ms_end | INT | | 방송 시작 기준 오프셋 (VOD-03 점프용) |
| created_at | TIMESTAMPTZ | | |

#### `ai_extractions` [P0] (AI-03~10, AI-13~14)

> **AI팀 ↔ 백엔드 계약의 핵심 테이블.** AI Agent가 초안을 쓰고, 판매자가 승인하면 products로 승격된다.

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| broadcast_id | BIGINT | FK, NOT NULL | |
| product_id | BIGINT | FK→products, NULL | 게시(승인) 후 연결 |
| stt_transcript_id | BIGINT | FK, NULL | 근거 발화 (AI-06) |
| trigger_type | TEXT | CHECK: `voice/button/auto` | AI-04 음성 트리거(P0), auto는 P1(AI-11) |
| keyframe_s3_keys | TEXT[] | | 트리거 전후 프레임 2~3장 (AI-03) |
| draft_json | JSONB | NOT NULL | **AI 생성 초안** — 스키마는 §9 참조 |
| final_json | JSONB | NULL | 판매자 수정 반영본 (AI-08). ADMIN-05 품질 리뷰용 비교쌍 |
| status | TEXT | CHECK: `pending/approved/rejected/expired` | 판매자 승인 흐름 |
| model / prompt_version | TEXT | NOT NULL | AI-14. 예: `gpt-4o-mini` / `extract-v3` |
| confidence | REAL | | AI-06 필수 |
| latency_ms | INT | | NFR-04(5초) 모니터링 |
| cost_usd_micro | BIGINT | | AI-13 비용 (마이크로달러 정수) |
| created_at / decided_at | TIMESTAMPTZ | | 트리거 시각 / 승인·거절 시각 |

- 인덱스: `(broadcast_id, created_at DESC)`, `(status)`

---

### 5-5. PROD — 상품

#### `products` [P0] (PROD-01~06)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| public_id | UUID | UNIQUE | |
| seller_id | BIGINT | FK→users, NOT NULL | |
| broadcast_id | BIGINT | FK→broadcasts, **NULL 허용** | ⭐ 방송 종료 후에도 상품은 생존(PROD-06) |
| title | TEXT | NOT NULL | |
| description | TEXT | | |
| price | BIGINT | NOT NULL, CHECK > 0 | 원 단위 |
| attributes | JSONB | DEFAULT '{}' | 색상/소재/사이즈/연식 등 (AI 추출 필드) |
| condition_note | TEXT | | 하자 설명 |
| defects_confirmed | BOOLEAN | DEFAULT false | PROD-07 "하자 없음" 명시 확인 |
| thumbnail_s3_key | TEXT | | 카드 썸네일 |
| status | TEXT | CHECK: `draft/on_sale/reserved/sold/canceled` | §6 상태 머신 |
| ai_assisted | BOOLEAN | DEFAULT false | AI-09 배지 표시용 |
| broadcast_offset_ms | INT | NULL | 방송 내 소개 시점 (VOD-03 점프) |
| published_at / sold_at | TIMESTAMPTZ | | |
| created_at / updated_at | TIMESTAMPTZ | | |

- **재고 컬럼 없음** — 1점물 전제. 수량 개념이 생기면 별도 논의.
- 인덱스: `(broadcast_id, status)`, `(seller_id, created_at DESC)`, `(status, published_at DESC)` — 종료 후 일반 판매 목록(PROD-06)
- `status`는 **orders/reservations에서 파생된 캐시**. 전이는 반드시 이력에 기록 ↓

#### `product_images` [P0]

`id, product_id FK(CASCADE), s3_key, sort_order, source CHECK(keyframe/upload)` — 키프레임 출처 구분

#### `product_status_history` [P0] (PROD-03, ADMIN-04)

`id, product_id FK, from_status, to_status, actor_type CHECK(seller/buyer/system/admin), actor_id, reason, created_at`
— 인덱스 `(product_id, created_at)`

---

### 5-6. ORD — 구매/결제 ⭐ 중복판매 0건의 핵심

#### `wishlists` [P0] (명세 §7: 장바구니 대신 위시리스트)

| 컬럼 | 타입 | 제약 |
|---|---|---|
| user_id | BIGINT | FK→users |
| product_id | BIGINT | FK→products |
| created_at | TIMESTAMPTZ | |
- **PK `(user_id, product_id)`** — 중복 찜 방지

#### `reservations` [P0] (ORD-01~03, ORD-08)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| product_id | BIGINT | FK, NOT NULL | |
| user_id | BIGINT | FK, NOT NULL | |
| status | TEXT | CHECK: `active/expired/converted/canceled` | |
| expires_at | TIMESTAMPTZ | NOT NULL | 생성 +3분 (ORD-02) |
| created_at | TIMESTAMPTZ | | |

- ⭐ **부분 유니크**: `UNIQUE(product_id) WHERE status='active'` → 동시 선점 1인만 성공
- 만료 처리: `expires_at` 지난 active를 **10초 주기 스윕 잡**이 `expired`로 전환 + 상품 `on_sale` 복귀. Redis 키 만료 알림은 보조 수단(유실 가능).

#### `orders` [P0] (ORD-04~08)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| public_id | UUID | UNIQUE | 토스 orderId로 사용 |
| product_id | BIGINT | FK, NOT NULL | |
| buyer_id | BIGINT | FK→users, NOT NULL | |
| seller_id | BIGINT | FK→users, NOT NULL | 비정규화(정산·조회 편의) |
| reservation_id | BIGINT | FK, NULL | 선점→주문 전환 추적 |
| amount | BIGINT | NOT NULL | 결제금액. **배송비 무료** → 상품가 = 결제가 |
| status | TEXT | CHECK: `pending_payment/paid/shipped/delivered/canceled/refunded` | §6 |
| payment_key | TEXT | NULL | 토스 paymentKey (카드정보 비저장, NFR-07) |
| recipient_name / recipient_phone / recipient_addr1 / recipient_addr2 / recipient_zip | TEXT | | ORD-07 배송지. **암호화 대상(NFR-08)** — P0은 앱 레벨 암호화, P1 pgcrypto |
| paid_at / canceled_at | TIMESTAMPTZ | | |
| created_at / updated_at | TIMESTAMPTZ | | |

- ⭐⭐ **중복 판매 0건의 물리적 보증**:
  `UNIQUE(product_id) WHERE status IN ('pending_payment','paid','shipped','delivered')`
  → Redis 락이 뚫려도(버그·장애) 같은 상품에 활성 주문 2개는 **DB가 거부**한다.
- 인덱스: `(buyer_id, created_at DESC)` — 주문 내역(ORD-09)

#### `payment_events` [P0] (ORD-05, ORD-06)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| order_id | BIGINT | FK, NULL | 매칭 실패 웹훅도 일단 저장 |
| provider | TEXT | DEFAULT `toss` | ⚠️ 토스 **TEST API** 사용 |
| event_type | TEXT | | 예: `PAYMENT.DONE`, `PAYMENT.CANCELED` |
| idempotency_key | TEXT | **UNIQUE, NOT NULL** | ⭐ 웹훅 중복 수신 방어. `paymentKey:status` 조합 |
| payload | JSONB | NOT NULL | 원문 전체 보관 (분쟁·디버깅) |
| processed_at | TIMESTAMPTZ | NULL | NULL = 미처리 (재처리 큐 역할) |
| created_at | TIMESTAMPTZ | | |

- 처리 규칙: **INSERT 성공 = 최초 수신** → 처리 진행. UNIQUE 충돌 = 중복 웹훅 → 200 응답 후 무시.

#### `shipments` [P1] (ORD-10) — `order_id, carrier, tracking_no, shipped_at, delivered_at`
#### `settlements` [P1] (ORD-12) — `seller_id, order_id, gross/fee/net BIGINT, status, settled_at`

---

### 5-7. VOD [P1~P2]

#### `recordings` [P1] (VOD-01)

`id, broadcast_id FK, egress_id TEXT, s3_key, duration_ms, status CHECK(recording/done/failed), created_at`
- 타임스탬프 점프(VOD-03)는 `products.broadcast_offset_ms` + `stt_transcripts.offset_ms_*`로 이미 커버.

---

### 5-8. ADMIN [P1]

#### `reports` [P1] (ADMIN-02)

`id, reporter_id FK, target_type CHECK(broadcast/product/chat_message/user), target_id BIGINT, reason TEXT, status CHECK(open/resolved/dismissed), resolved_by, created_at`

---

### 5-9. SEARCH — 이미지 유사도 검색 (pgvector) 🔍

> 담당: DBA. 임베딩 모델 서빙은 AI팀 FastAPI 서버 공유(결정 #8).
> **pgvector 확장은 P0 마이그레이션에 포함**시킨다(나중에 넣으면 재배포 부담).

#### `catalog_items` [P1] — 크롤링한 외부 상품 (검색 코퍼스)

| 컬럼 | 타입 | 제약 | 설명 |
|---|---|---|---|
| id | BIGINT IDENTITY | PK | |
| source_site | TEXT | NOT NULL | 예: `fruitsfamily` |
| source_url | TEXT | **UNIQUE** | 증분 크롤링 중복 방지 |
| title / brand / category | TEXT | | |
| price | BIGINT | NULL | 참고가 |
| image_s3_key | TEXT | | 원본 재배포 최소화 — 썸네일만 |
| image_hash | TEXT | | perceptual hash 중복 감지 |
| status | TEXT | CHECK: `active/stale/removed` | 원본 삭제 감지 |
| crawled_at / created_at | TIMESTAMPTZ | | |

#### `catalog_embeddings` [P1] — 외부 카탈로그 벡터

`item_id BIGINT PK FK→catalog_items, embedding vector(512) NOT NULL, model_version TEXT NOT NULL, created_at`
- 인덱스: **HNSW** `(embedding vector_cosine_ops)`
- 모델 교체 대비 분리 테이블 + `model_version` 필수.

#### `product_embeddings` [P1] — 자사 상품 벡터 (AI-12 중복 카드 방지 + "비슷한 상품")

`product_id BIGINT PK FK→products, embedding vector(512) NOT NULL, model_version TEXT NOT NULL, created_at`

**검색 쿼리 (개념)**
```sql
SELECT ci.id, ci.title, 1 - (ce.embedding <=> :q) AS similarity
FROM catalog_embeddings ce JOIN catalog_items ci ON ci.id = ce.item_id
WHERE ci.status = 'active' AND ce.model_version = :ver
ORDER BY ce.embedding <=> :q LIMIT 20;
```

---

## 6. 상태 머신 (전이 규칙 — 백엔드 구현 기준)

### products.status (PROD-03)
```
draft ──(판매자 승인/게시)──> on_sale ──(선점 성공)──> reserved ──(결제 완료)──> sold
                                ▲                        │
                                └──(3분 만료·결제 실패)────┘
on_sale | draft ──(판매자 취소)──> canceled
```
- `reserved → on_sale` 복귀와 `reserved → sold` 확정은 **모두 트랜잭션 안에서** reservations/orders와 함께 갱신.
- 모든 전이는 `product_status_history`에 1행 기록.

### orders.status
```
pending_payment ──(웹훅 DONE)──> paid ──> shipped ──> delivered      [P1: shipped 이후]
pending_payment ──(만료·실패)──> canceled
paid ──(청약철회, P1)──> refunded
```

### reservations.status
```
active ──(3분 경과, 스윕 잡)──> expired
active ──(결제 완료)──> converted
active ──(사용자 취소·결제 실패)──> canceled
```

### broadcasts.status
```
scheduled → live → ended        (역방향 금지)
```

---

## 7. 동시성·정합성 설계 (NFR-05: 중복 판매 0건)

**3중 방어선**

| 층 | 수단 | 역할 |
|---|---|---|
| 1차 | Redis `SET lock:product:{id} {user} NX PX 180000` | 빠른 선점 응답(ORD-03 즉시 실패 안내) |
| 2차 | `reservations` 부분 유니크 `(product_id) WHERE active` | Redis 장애 시에도 DB가 선점 1인 보장 |
| 3차 | `orders` 부분 유니크 `(product_id) WHERE 활성상태)` | **최종 보증.** 어떤 경로로도 활성 주문 2개 불가 |

**선점 → 결제 → 확정 시퀀스**
```
구매 클릭
 → Redis SET NX (실패 → "이미 선점됨" 즉시 응답)
 → INSERT reservations(active, expires_at=now()+3m)   ← 유니크 충돌 시 롤백+락 해제
 → UPDATE products SET status='reserved' + history 기록
 → 토스 결제창 (orderId = orders.public_id)
 → 웹훅 수신 → payment_events INSERT (idempotency_key UNIQUE, 충돌=중복=무시)
 → 트랜잭션: orders paid + reservations converted + products sold + history
 → Redis Pub/Sub → LiveKit 데이터채널 "SOLD OUT" 브로드캐스트 (PROD-04)
```

**만료 스윕 잡 (10초 주기)**
```sql
UPDATE reservations SET status='expired'
WHERE status='active' AND expires_at < now();
-- + 해당 상품 on_sale 복귀 + history + Redis 락 정리 + 카드 상태 브로드캐스트
```

---

## 8. Redis 키 스키마

| 키 | 타입 | TTL | 용도 |
|---|---|---|---|
| `lock:product:{product_id}` | STRING (SET NX PX) | 180s | 선점 락 (값=user_id) |
| `stt:{broadcast_id}` | LIST (LPUSH+LTRIM) | 방송 종료 시 DEL | STT 롤링 버퍼 최근 60초 |
| `viewer:{broadcast_id}` | STRING (INCR/DECR) | 방송 종료 시 DEL | 시청자 수 (VIEW-04) |
| `ch:broadcast:{id}` | Pub/Sub 채널 | - | 카드 게시·SOLD OUT·시스템 메시지 팬아웃 |

> Redis는 전부 **재구축 가능한 데이터만**. 영속 데이터를 Redis에만 두지 말 것.

---

## 9. AI팀 협업 계약 — `draft_json` 스키마 ⭐

> `ai_extractions.draft_json`에 AI Agent가 넣는 JSON. **이 스키마가 AI↔백엔드 인터페이스.**
> 필드 추가는 자유(JSONB), **아래 필수 필드는 제거·개명 금지.**

```jsonc
{
  "title": "칼하트 디트로이트 자켓 M",        // 필수
  "description": "판매자 설명 요약...",        // 필수
  "price": 85000,                             // 필수, 정수(원). 발화에서 파싱(AI-07). 못 찾으면 null
  "attributes": {
    "color": "브라운",
    "material": "코튼 덕",
    "size": "M",
    "brand": "Carhartt",                      // AI-06: 라벨 확인 or 판매자 명시 언급 시에만
    "era": null                               // 근거 없으면 null (추측 금지)
  },
  "defects": ["소매 끝 미세 스크래치"],        // 하자. 없으면 []
  "evidence": {                               // AI-06 근거 기반 출력
    "brand_source": "label_visible",          // label_visible | seller_mentioned | null
    "stt_quote": "이거는 칼하트 디트로이트..."  // 근거 발화 원문
  },
  "confidence": 0.86                          // 필수 (AI-06)
}
```

**흐름 계약**
1. AI Agent: 음성 트리거 감지 → 키프레임 S3 업로드 → `ai_extractions` INSERT (`status=pending`, draft_json 포함) — **NFR-04: 트리거→INSERT 5초 이내**
2. 백엔드: pending 감지(폴링 or Pub/Sub) → 판매자 승인 UI 푸시 (AI-08)
3. 판매자 승인: 백엔드가 `products` INSERT + `ai_extractions.status=approved, final_json=수정본, product_id 연결` → 카드 브로드캐스트 (NFR-03: 1초 이내)
4. 거절: `status=rejected`. 일정 시간 무응답: `expired`.

---

## 10. 개인정보·보안 (NFR-07~09)

| 항목 | P0 | P1 |
|---|---|---|
| 배송지·연락처 | 앱 레벨 암호화(AES) 후 저장 | pgcrypto/KMS 컬럼 암호화 전환 |
| 카드 정보 | **저장하지 않음** (토스 paymentKey만) | 동일 |
| 사업자번호·계좌 | - (P1 테이블) | 암호화 필수 |
| 탈퇴 처리 | `users.status=withdrawn` + PII 마스킹 배치 | 보존의무(전자상거래법) 필드 분리 |
| AI 표기 | `products.ai_assisted` → 프론트 배지 (AI-09, NFR-09) | |

---

## 11. P0 구축 체크리스트 (백엔드 착수 순서 제안)

- [ ] 1. `db/schema.sql` 실행 (pgvector 확장 포함) → P0 테이블 12개
- [ ] 2. 시드: 테스트 유저(구매자/판매자/관리자) + 샘플 방송
- [ ] 3. 선점 API: Redis 락 + reservations + 상태 전이 (동시 100클릭 테스트 필수)
- [ ] 4. 만료 스윕 잡 (10초)
- [ ] 5. 토스 TEST 결제 + 웹훅 핸들러 (payment_events 멱등 확인: 같은 웹훅 2회 전송 테스트)
- [ ] 6. AI팀과 draft_json 스키마 리뷰 → ai_extractions 연동
- [ ] 7. 채팅 배치 INSERT + 시스템 메시지
- [ ] 8. 방송 종료 훅: peak_viewers 체크포인트 + 미판매 상품 일반 전환

**P0 테이블 12개**: users, broadcasts, chat_messages, stt_transcripts, ai_extractions, products, product_images, product_status_history, wishlists, reservations, orders, payment_events

---

## 12. 이 문서의 유지 규칙

1. 스키마 변경 = **이 문서 §5 + `db/schema.sql` 동시 수정** + §0 변경 이력 추가.
2. 상태값 추가/변경 시 §6 상태 머신도 갱신 (백엔드 구현 기준이므로).
3. draft_json 필드 변경은 **AI팀 합의 필수** (§9).
4. 결정 번복은 §1 표를 고치고 사유를 남긴다.
