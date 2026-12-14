# PyInstaller 설정 (macOS): ChristmasGame.app 을 만든다. GitHub Actions(.github/workflows/build-desktop.yml)나 Mac 에서
#   python -m PyInstaller --noconfirm ChristmasGame_mac.spec
# 데이터(DB·업로드·백업)는 ~/Library/Application Support/ChristmasGame2026 에 따로 저장된다.
from PyInstaller.utils.hooks import collect_submodules
block_cipher = None
a = Analysis(
    ['ChristmasGame.py'],
    pathex=['.'],
    datas=[('static', 'static'), ('games', 'games'), ('app/seed', 'app/seed')],
    hiddenimports=['waitress', 'qrcode.image.pil', 'PIL.WebPImagePlugin', 'openpyxl'] + collect_submodules('app'),
    excludes=['pytest'],
    cipher=block_cipher,
)
pyz = PYZ(a.pure, a.zipped_data, cipher=block_cipher)
exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name='ChristmasGame', console=False, upx=False)
coll = COLLECT(exe, a.binaries, a.zipfiles, a.datas, name='ChristmasGame', upx=False)
app = BUNDLE(coll, name='ChristmasGame.app', icon=None, bundle_identifier='kr.academy.christmasgame2026',
             info_plist={'CFBundleName': 'ChristmasGame', 'CFBundleDisplayName': 'ChristmasGame',
                         'NSHighResolutionCapable': True, 'LSMinimumSystemVersion': '11.0',
                         'NSLocalNetworkUsageDescription': '학원 Wi-Fi 의 학생 휴대폰이 이 컴퓨터의 게임 서버에 접속합니다.'})
