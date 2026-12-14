이 폴더의 NFC 태그 URL 목록과 QR코드는 "예시 서버 주소 http://192.168.0.10:8080" 기준으로 만든 것입니다.
행사장 서버 컴퓨터의 실제 IP·포트가 다르면 관리자 화면 > NFC 태그 관리 에서 URL·QR을 다시 받거나
  python tools/export_tags.py --base http://실제IP:포트 --out output
으로 다시 만드세요. (태그 URL 에는 태그 코드만 들어 있어 게임·협찬 변경 시에는 다시 만들 필요가 없습니다.)
