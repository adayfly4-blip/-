# 피지오모션 예약앱 (설치형)

회원이 문자로 받은 링크를 눌러 휴대폰 홈 화면에 설치하고, 휴대폰 번호 + 비밀번호(숫자 6자리)로 로그인해 1:1 수업을 예약하는 앱입니다.
같은 화면에서 원장·강사는 일정, 회원, 회원권, 체형 평가, 매출을 관리합니다.

- 앱 주소: `https://adayfly4-blip.github.io/-/booking/`
- 서버(데이터 저장): Supabase 무료 플랜
- 서버 연결 전에는 **체험 모드**(예시 데이터, 저장 안 됨)로 열립니다.

## 처음 설정 (원장님, 한 번만)

1. [supabase.com](https://supabase.com) 가입 → **New project** (Region: Northeast Asia (Seoul))
2. 왼쪽 **SQL Editor** → New query → `supabase-setup.sql` 내용을 전부 붙여넣고 **Run**
3. **Authentication → Sign In / Providers → Email** 에서 **Confirm email 끄기** → Save
   (휴대폰 번호로 가입하는 방식이라 이메일 확인을 쓰지 않아요)
4. 프로젝트 화면 위쪽 **Connect** 버튼(또는 **Project Settings → API Keys**)에서 두 값을 복사
   - Project URL (`https://xxxx.supabase.co`)
   - **Publishable key** (`sb_publishable_...`) — 예전 프로젝트라면 anon public 키(`eyJ...`)도 돼요
5. 두 값을 `config.js`에 넣고 저장 → 깃허브에 올리면 끝
6. 앱 주소로 들어가 **원장님 휴대폰 번호로 가장 먼저 가입** → "이 계정을 원장(관리자)으로 지정" 누르기

> **Secret key**(`sb_secret_...`)나 `service_role` 키는 절대 `config.js`에 넣지 마세요. Publishable 키는 공개돼도 괜찮아요(데이터는 서버 보안 규칙으로 보호됩니다).

## 회원 설치 방법 (문자로 안내)

1. 문자 링크를 **크롬**(아이폰은 **사파리**)으로 열기 — 카카오톡에서 열면 자동으로 외부 브라우저로 넘어가요
2. 회원 가입: 이름, 휴대폰 번호, 비밀번호 6자리
3. 화면 아래 **'설치'** 버튼(아이폰은 공유 → 홈 화면에 추가)

센터에 먼저 등록해 둔 회원은 같은 휴대폰 번호로 가입하면 회원권·기록이 자동으로 연결됩니다.

## 권한

| | 회원 | 관리자(원장·강사) |
|---|---|---|
| 수업 시간표·공지 | 보기 | 보기·수정 |
| 내 회원정보·회원권·알림 | 내 것만 | 전체 |
| 예약 | 내 예약 만들기, 마감 전 취소(서버에서 마감·취소 횟수 확인) | 전체 |
| 매출·체형 평가·사진 | 안 보임 | 전체 |

- 강사는 회원으로 가입한 뒤 MY → '관리자 권한 요청', 원장님이 설정에서 승인합니다.
- 회원이 비밀번호를 잊으면: Supabase → Authentication → Users에서 해당 번호(`01012345678@phone.physiomotion.app`)를 찾아 비밀번호를 새로 정해 주세요.

## 파일

| 파일 | 내용 |
|---|---|
| `index.html` | 앱 전체 |
| `config.js` | 서버 주소와 키 |
| `supabase-setup.sql` | 서버 테이블·보안 규칙·함수·사진 저장소 설정 |
| `manifest.json`, `sw.js`, `icon-*.png` | 홈 화면 설치용 |
