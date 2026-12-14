{{flutter_js}}
{{flutter_build_config}}

// 외부 요청 0: CanvasKit 은 빌드 폴더(--no-web-resources-cdn), 대체 글꼴 주소도 같은 서버의 빈 경로로.
// 서비스 워커(PWA)는 쓰지 않는다.
_flutter.loader.load({
  config: {
    fontFallbackBaseUrl: "assets/fonts-fallback/",
  },
});
