# API 명세 — AI (이미지 유사검색 · 가상 피팅)

> 공통 규칙 적용: 외부 `/api/v1`, 내부·배치 `/internal/v1`, 회원 인증 `Authorization: Bearer {accessToken}`,
> 시각 ISO 8601(UTC 저장), 금액 원화 정수(DB `DECIMAL(15,2)`, `KRW`), 목록은 커서 페이지네이션,
> 오류 본문 `success=false` + `error.code/message/fieldErrors`.
> ⚠️ 이미지 유사검색은 **pgvector(PostgreSQL)** 전제. MySQL 확정 시 벡터 저장 방식 재설계 필요.

---

# 1. 사진 유사상품 검색 (SRCH-01)

## 개요
업로드한 사진과 시각적으로 유사한 상품을 임베딩 벡터 검색으로 반환합니다.
- 연계 요구사항: `SRCH-01`
- 우선순위: **중**
- 정합성: **와이어프레임 포함**(검색 결과 화면)

## Request URL
`/api/v1/search/image`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `POST`
- 인증: **공개** (비로그인 허용, 로그인 시 개인화 가능)

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| Content-Type | Y | multipart/form-data | 이미지 업로드 |
| Authorization | N | Bearer {accessToken} | 로그인 시 |

## Path Variables
없음

## Query Parameters
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| category | string | N | 카테고리 필터 |
| maxPrice | integer | N | 최대 가격 필터(KRW) |
| limit | integer | N | 결과 개수(기본 20) |
| cursor | string | N | 커서 페이지네이션 |

## Request Body
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| image | file | Y | 쿼리 사진(jpg/png, ≤5MB). 저장하지 않고 임베딩만 |

## Request Example
```
POST /api/v1/search/image HTTP/1.1
Content-Type: multipart/form-data; boundary=----x
------x
Content-Disposition: form-data; name="image"; filename="q.jpg"
<binary>
------x--
```

## 프론트엔드 예시 코드
```jsx
import axios from "axios";
const form = new FormData();
form.append("image", file);
const response = await axios.post(
  `${API_BASE_URL}/api/v1/search/image?limit=20`,
  form,
  { headers: { "Content-Type": "multipart/form-data" } }
);
console.log(response.data);
```

## 200 OK
```json
{
  "success": true,
  "data": {
    "results": [
      {
        "productId": 123,
        "title": "90s 리바이스 데님 자켓",
        "brand": "리바이스",
        "thumbnailUrl": "https://cdn.example.com/p/123.jpg",
        "price": 89000,
        "status": "ON_SALE",
        "similarity": 0.87
      }
    ],
    "nextCursor": null
  }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| results | array | 유사 상품 목록 |
| results[].productId | integer | 상품 ID |
| results[].title | string | 상품명 |
| results[].brand | string | 브랜드 |
| results[].thumbnailUrl | string | 대표 이미지 URL |
| results[].price | integer | 가격(KRW) |
| results[].status | string | 판매 상태 |
| results[].similarity | number | 코사인 유사도(0~1) |
| nextCursor | string | 다음 페이지 커서(없으면 null) |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 400 | VALIDATION_ERROR | 이미지 없음·형식 오류 |
| 413 | PAYLOAD_TOO_LARGE | 파일 용량 초과 |
| 422 | EMBEDDING_FAILED | 임베딩 생성 실패 |
| 500 | INTERNAL_ERROR | 검색 처리 오류 |
```json
{ "success": false, "error": { "code": "VALIDATION_ERROR", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`catalog_items`, `catalog_embeddings`(pgvector, HNSW)

## 구현 메모
- 쿼리 이미지는 저장하지 않고 임베딩만 생성(FashionCLIP). 벡터공간 일치 위해 색인·쿼리 동일 모델 버전 사용.
- pgvector `ORDER BY embedding <=> :q` + 코사인. 유사도 임계값 미만은 제외.
- 필터(category/maxPrice)는 벡터검색과 하이브리드로 결합.

---

# 2. 상품 유사상품 조회 (SRCH-01)

## 개요
특정 상품과 시각적으로 유사한 상품을, 이미 저장된 벡터를 재사용해 반환합니다(상세페이지 "비슷한 상품").
- 연계 요구사항: `SRCH-01`
- 우선순위: **중**
- 정합성: **와이어프레임 포함**(상품 상세)

## Request URL
`/api/v1/products/{productId}/similar`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `GET`
- 인증: **공개**

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| Authorization | N | Bearer {accessToken} | 로그인 시 |

## Path Variables
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| productId | integer | Y | 기준 상품 ID |

## Query Parameters
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| limit | integer | N | 결과 개수(기본 20) |
| cursor | string | N | 커서 페이지네이션 |

## Request Body
없음

## Request Example
```
GET /api/v1/products/123/similar?limit=20 HTTP/1.1
```

## 프론트엔드 예시 코드
```jsx
import axios from "axios";
const response = await axios.get(
  `${API_BASE_URL}/api/v1/products/${productId}/similar?limit=20`
);
console.log(response.data);
```

## 200 OK
```json
{
  "success": true,
  "data": {
    "results": [
      { "productId": 456, "title": "빈티지 카디건", "brand": "unknown",
        "thumbnailUrl": "https://cdn.example.com/p/456.jpg", "price": 42000,
        "status": "ON_SALE", "similarity": 0.81 }
    ],
    "nextCursor": null
  }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| results | array | 유사 상품 목록(1번과 동일 구조) |
| nextCursor | string | 다음 페이지 커서 |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 400 | VALIDATION_ERROR | 파라미터 형식 오류 |
| 404 | NOT_FOUND | 상품 없음 또는 임베딩 미생성 |
| 500 | INTERNAL_ERROR | 검색 처리 오류 |
```json
{ "success": false, "error": { "code": "NOT_FOUND", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`products`, `catalog_embeddings`

## 구현 메모
- 기준 상품의 저장 벡터로 검색(재임베딩 없음) → 빠르고 저렴.
- 자기 자신 제외, 판매완료 제외 옵션.

---

# 3. 상품 이미지 임베딩 색인 (SRCH-02, 내부)

## 개요
상품/카탈로그 이미지를 임베딩해 벡터 색인에 upsert 합니다. 상품 등록·크롤링 적재 시 트리거되는 내부 API입니다.
- 연계 요구사항: `SRCH-02`
- 우선순위: **하**
- 정합성: **와이어프레임 제외**

## Request URL
`/internal/v1/catalog/items/{itemId}/embed`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `POST`
- 인증: **내부(S2S)** — 외부 노출 금지

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| X-Internal-Token | Y | {internalToken} | 서비스 간 인증 |

## Path Variables
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| itemId | integer | Y | 카탈로그 아이템 ID |

## Query Parameters
없음

## Request Body
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| imageS3Key | string | N | 지정 이미지(미지정 시 아이템 대표이미지) |
| modelVersion | string | N | 임베딩 모델 버전(미지정 시 현재 기본) |

## Request Example
```
POST /internal/v1/catalog/items/61/embed HTTP/1.1
X-Internal-Token: ...
Content-Type: application/json

{ "modelVersion": "fashionclip-v2" }
```

## 프론트엔드 예시 코드
```
(내부 서비스 호출 전용 — 프론트엔드 호출 없음)
```

## 202 Accepted
```json
{
  "success": true,
  "data": { "itemId": 61, "status": "QUEUED", "modelVersion": "fashionclip-v2" }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| itemId | integer | 대상 아이템 ID |
| status | string | QUEUED / EMBEDDED |
| modelVersion | string | 사용 모델 버전 |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 401 | UNAUTHORIZED | 내부 토큰 없음·오류 |
| 404 | NOT_FOUND | 아이템·이미지 없음 |
| 422 | EMBEDDING_FAILED | 임베딩 생성 실패 |
```json
{ "success": false, "error": { "code": "EMBEDDING_FAILED", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`catalog_items`, `catalog_embeddings`

## 구현 메모
- `(itemId, modelVersion)` 기준 upsert → 멱등. 재호출해도 중복 벡터 없음.
- 임베딩 생성은 GPU 배치. 이미지는 S3에서 읽음.

---

# 4. 카탈로그 전체 재색인 (SRCH-02, 내부)

## 개요
임베딩 모델 버전 변경 시 카탈로그 전체를 재임베딩하는 배치 작업을 시작합니다.
- 연계 요구사항: `SRCH-02`
- 우선순위: **하**
- 정합성: **와이어프레임 제외**

## Request URL
`/internal/v1/catalog/reindex`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `POST`
- 인증: **내부(S2S)**

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| X-Internal-Token | Y | {internalToken} | 서비스 간 인증 |

## Path Variables
없음

## Query Parameters
없음

## Request Body
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| modelVersion | string | Y | 재색인에 사용할 모델 버전 |
| batchSize | integer | N | 배치 크기(기본 100) |

## Request Example
```
POST /internal/v1/catalog/reindex HTTP/1.1
X-Internal-Token: ...
Content-Type: application/json

{ "modelVersion": "fashionclip-v2", "batchSize": 100 }
```

## 프론트엔드 예시 코드
```
(내부·운영 호출 전용 — 프론트엔드 호출 없음)
```

## 202 Accepted
```json
{
  "success": true,
  "data": { "jobId": "reindex-20260721-01", "totalItems": 5231, "status": "PROCESSING" }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| jobId | string | 재색인 작업 ID |
| totalItems | integer | 대상 아이템 수 |
| status | string | 작업 상태 |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 400 | VALIDATION_ERROR | modelVersion 누락 |
| 401 | UNAUTHORIZED | 내부 토큰 오류 |
| 409 | CONFLICT | 이미 진행 중인 재색인 존재 |
```json
{ "success": false, "error": { "code": "CONFLICT", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`catalog_items`, `catalog_embeddings`

## 구현 메모
- 신·구 벡터공간 불일치 방지 위해 모델 교체 시 필수. 진행 상황은 job으로 추적.
- 재색인 중에도 검색은 이전 `modelVersion`으로 계속 서비스 → 완료 후 스위치.

---

# 5. 가상 피팅 생성 요청 (VTON-01)

## 개요
사람 사진과 상품 옷 이미지를 입력받아 가상 피팅 이미지를 비동기로 생성합니다.
- 연계 요구사항: `VTON-01`
- 우선순위: **중**
- 정합성: **와이어프레임 포함**(피팅 요청·로딩)

## Request URL
`/api/v1/tryon`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `POST`
- 인증: **회원**

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| Authorization | Y | Bearer {accessToken} | 사용자 Access Token |
| Idempotency-Key | N | {uuid} | 중복 생성 방지(권장) |
| Content-Type | Y | multipart/form-data | 이미지 업로드 |

## Path Variables
없음

## Query Parameters
없음

## Request Body
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| personImage | file | Y | 사람 사진(jpg/png, ≤5MB) |
| productId | integer | Y | 입힐 상품 ID(대표이미지를 옷 소스로 사용) |

## Request Example
```
POST /api/v1/tryon HTTP/1.1
Authorization: Bearer {accessToken}
Idempotency-Key: 6f1e...-b2
Content-Type: multipart/form-data; boundary=----x
------x
Content-Disposition: form-data; name="personImage"; filename="me.jpg"
<binary>
------x
Content-Disposition: form-data; name="productId"

123
------x--
```

## 프론트엔드 예시 코드
```jsx
import axios from "axios";
const form = new FormData();
form.append("personImage", file);
form.append("productId", productId);
const response = await axios.post(`${API_BASE_URL}/api/v1/tryon`, form, {
  headers: {
    Authorization: `Bearer ${accessToken}`,
    "Idempotency-Key": crypto.randomUUID(),
  },
});
console.log(response.data); // { jobId, status: "PROCESSING" }
```

## 202 Accepted
```json
{
  "success": true,
  "data": { "jobId": "tryon-8f3a2b", "status": "PROCESSING" }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| jobId | string | 생성 작업 ID(결과 조회에 사용) |
| status | string | PROCESSING |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 400 | VALIDATION_ERROR | 사진 없음·형식 오류·productId 누락 |
| 401 | UNAUTHORIZED | 인증 토큰 없음·만료 |
| 404 | NOT_FOUND | 상품 없음 |
| 409 | CONFLICT | 동일 Idempotency-Key 재요청 |
| 422 | UNPROCESSABLE | 사람·의류 인식 실패 |
| 429 | RATE_LIMITED | 생성 요청 과다 |
```json
{ "success": false, "error": { "code": "VALIDATION_ERROR", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`tryon_jobs`, `products`

## 구현 메모
- 생성 5~30초라 **비동기(202 + jobId)**. Redis 큐에 적재, 워커가 VTON 모델 추론.
- 사람 사진·결과는 S3 저장(사람 사진은 만료 짧게). DB엔 key만.
- `Idempotency-Key`로 중복 생성(비싼 연산) 차단. `tryon_jobs`에 model_version 기록.

---

# 6. 가상 피팅 결과 조회 (VTON-01)

## 개요
가상 피팅 작업의 상태와 결과 이미지 URL을 조회합니다(폴링).
- 연계 요구사항: `VTON-01`
- 우선순위: **중**
- 정합성: **와이어프레임 포함**(결과 화면)

## Request URL
`/api/v1/tryon/{jobId}`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `GET`
- 인증: **회원**

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| Authorization | Y | Bearer {accessToken} | 사용자 Access Token |

## Path Variables
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| jobId | string | Y | 생성 작업 ID |

## Query Parameters
없음

## Request Body
없음

## Request Example
```
GET /api/v1/tryon/tryon-8f3a2b HTTP/1.1
Authorization: Bearer {accessToken}
```

## 프론트엔드 예시 코드
```jsx
import axios from "axios";
const response = await axios.get(`${API_BASE_URL}/api/v1/tryon/${jobId}`, {
  headers: { Authorization: `Bearer ${accessToken}` },
});
console.log(response.data); // status: PROCESSING | DONE | FAILED
```

## 200 OK
```json
{
  "success": true,
  "data": {
    "jobId": "tryon-8f3a2b",
    "status": "DONE",
    "resultUrl": "https://cdn.example.com/tryon/8f3a2b.jpg",
    "createdAt": "2026-07-21T04:12:30Z"
  }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| jobId | string | 작업 ID |
| status | string | PROCESSING / DONE / FAILED |
| resultUrl | string | 결과 이미지 URL(DONE일 때, 서명 URL) |
| createdAt | string | 생성 요청 시각(ISO 8601, UTC) |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 401 | UNAUTHORIZED | 인증 토큰 없음·만료 |
| 403 | FORBIDDEN | 타인 작업 조회 |
| 404 | NOT_FOUND | 작업 없음 |
```json
{ "success": false, "error": { "code": "FORBIDDEN", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`tryon_jobs`

## 구현 메모
- 소유권 검증: `tryon_jobs.user_id == 인증 사용자`.
- 결과 URL은 만료 짧은 서명 URL. FAILED 시 error 사유 포함.

---

# 7. 가상 피팅 기록 조회 (VTON-02)

## 개요
사용자 본인의 가상 피팅 이력을 목록으로 조회합니다.
- 연계 요구사항: `VTON-02`
- 우선순위: **하**
- 정합성: **와이어프레임 포함**(마이페이지)

## Request URL
`/api/v1/tryon/history`

## Protocol / HTTP Method
- Protocol: `REST`
- HTTP Method: `GET`
- 인증: **회원**

## Headers
| 이름 | 필수 | 예시 | 설명 |
| --- | --- | --- | --- |
| Authorization | Y | Bearer {accessToken} | 사용자 Access Token |

## Path Variables
없음

## Query Parameters
| 이름 | 타입 | 필수 | 설명 |
| --- | --- | --- | --- |
| limit | integer | N | 개수(기본 20) |
| cursor | string | N | 커서 페이지네이션 |

## Request Body
없음

## Request Example
```
GET /api/v1/tryon/history?limit=20 HTTP/1.1
Authorization: Bearer {accessToken}
```

## 프론트엔드 예시 코드
```jsx
import axios from "axios";
const response = await axios.get(`${API_BASE_URL}/api/v1/tryon/history?limit=20`, {
  headers: { Authorization: `Bearer ${accessToken}` },
});
console.log(response.data);
```

## 200 OK
```json
{
  "success": true,
  "data": {
    "items": [
      {
        "jobId": "tryon-8f3a2b",
        "productId": 123,
        "thumbnailUrl": "https://cdn.example.com/tryon/8f3a2b_thumb.jpg",
        "resultUrl": "https://cdn.example.com/tryon/8f3a2b.jpg",
        "status": "DONE",
        "createdAt": "2026-07-21T04:12:30Z"
      }
    ],
    "nextCursor": "eyJpZCI6MTAwfQ=="
  }
}
```

## Response Fields
| 필드 | 타입 | 설명 |
| --- | --- | --- |
| items | array | 피팅 기록 목록 |
| items[].jobId | string | 작업 ID |
| items[].productId | integer | 대상 상품 ID |
| items[].thumbnailUrl | string | 썸네일 URL |
| items[].resultUrl | string | 결과 이미지 URL |
| items[].status | string | 상태 |
| items[].createdAt | string | 생성 시각(ISO 8601, UTC) |
| nextCursor | string | 다음 페이지 커서(없으면 null) |

## Error Responses
| HTTP 상태 | 에러 코드 | 발생 조건 |
| --- | --- | --- |
| 401 | UNAUTHORIZED | 인증 토큰 없음·만료 |
```json
{ "success": false, "error": { "code": "UNAUTHORIZED", "message": "요청을 처리할 수 없습니다.", "fieldErrors": [] } }
```

## 관련 테이블
`tryon_jobs`

## 구현 메모
- 본인(`user_id`) 것만 조회. 커서 기반 페이지네이션.
