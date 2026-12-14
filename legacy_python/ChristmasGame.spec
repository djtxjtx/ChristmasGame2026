# PyInstaller 설정: Windows 에서 `pyinstaller ChristmasGame.spec` (tools\build_windows.bat 사용 권장)
# 정적 파일·게임 모듈·초기 구성안은 exe 안에 포함되고, 데이터(DB·로고)는 %LOCALAPPDATA% 에 따로 저장된다.
from PyInstaller.utils.hooks import collect_submodules
block_cipher = None
a = Analysis(
    ['ChristmasGame.py'],
    pathex=['.'],
    datas=[('static', 'static'), ('games', 'games'), ('app/seed', 'app/seed')],
    hiddenimports=['waitress', 'qrcode.image.pil', 'PIL.WebPImagePlugin', 'openpyxl', 'app.supervisor', 'app.event_state', 'app.final_results', 'app.rank_groups', 'app.roster', 'app.crowd', 'app.pickup', 'app.help_i18n', 'app.announce', 'app.helpreq', 'app.notice_feed', 'app.treasure', 'app.tag_setup'] + collect_submodules('app'),
    excludes=['pytest'],
    cipher=block_cipher,
)
pyz = PYZ(a.pure, a.zipped_data, cipher=block_cipher)
exe = EXE(pyz, a.scripts, a.binaries, a.zipfiles, a.datas, [],
          name='ChristmasGame', console=False, upx=False, icon=None)
