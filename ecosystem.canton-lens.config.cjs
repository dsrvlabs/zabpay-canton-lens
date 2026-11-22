// PM2 설정 — ZabPay 배포의 Canton Lens 백엔드.
//
// 운영 서버에 손으로 만들어 두었던 같은 이름의 파일을 레포로 옮긴 것이다. 이름
// (canton-lens-backend)은 서버에 이미 떠 있는 프로세스의 이름이다. PM2 는 이름으로 프로세스를
// 구분하므로, 이름을 바꾸면 기존 프로세스를 재시작하지 않고 하나를 더 띄운다.
//
// 백엔드는 빌드 단계가 없다 — Node 가 소스를 바로 실행한다. 설정은 apps/backend/.env 에서
// 읽는다 (`make fetch-secrets` 가 만든다). 프론트는 여기 없다 — 정적 파일이라 웹 서버가 직접 내보낸다.
module.exports = {
  apps: [
    {
      name: "canton-lens-backend",
      cwd: __dirname,
      script: "apps/backend/src/live/serve.mjs",
      node_args: "--env-file=apps/backend/.env",
    },
  ],
};
