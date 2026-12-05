"""Write prebuilt/visual-resources from this checkout's compiled visuals.

Run after a build with the full Xcode (scripts/build-visual-resources.py has
compiled them into build/visual-resources/<key>). Writes default.metallib,
Assets.car, visual-resources.json and manifest.json to the given folder (default:
prebuilt/visual-resources), so Command Line Tools-only builds can package them.
"""
import hashlib
import json
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
shaders = [ROOT / 'macos-native/Sources/SmokeAccretion.metal', ROOT / 'macos-native/Sources/TouchBarMoonPulse.metal']
catalog = ROOT / 'macos-native/Resources/Assets.xcassets'
target = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / 'prebuilt/visual-resources'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


# The compiled cache whose marker names exactly the current shaders.
expected = {p.name: sha(p) for p in shaders}
caches = [m.parent for m in (ROOT / 'build/visual-resources').glob('*/visual-resources.json')
          if json.loads(m.read_text()).get('shader_sha256') == expected]
if not caches:
    sys.exit('No compiled visuals for the current shaders; build once with the full Xcode first.')
cache = max(caches, key=lambda path: (path / 'visual-resources.json').stat().st_mtime)
target.mkdir(parents=True, exist_ok=True)
for name in ['default.metallib', 'Assets.car', 'visual-resources.json']:
    shutil.copy2(cache / name, target / name)
commit = subprocess.run(['git', '-C', str(ROOT), 'rev-parse', 'HEAD'], capture_output=True, text=True).stdout.strip()
manifest = {
    'about': 'Compiled Metal shaders and asset catalog from a full-Xcode build of MoonlightLG. Used only when this Mac '
             'has no Metal compiler or asset compiler (Command Line Tools without Xcode). Valid only while these source '
             'files are unchanged.',
    'built_from': commit or 'unknown',
    'outputs': {name: sha(target / name) for name in ['Assets.car', 'default.metallib']},
    'sources': {str(p.relative_to(ROOT)): sha(p) for p in [*shaders, *sorted(p for p in catalog.rglob('*') if p.is_file())]},
}
(target / 'manifest.json').write_text(json.dumps(manifest, indent=1, sort_keys=True) + '\n')
print('Prebuilt visuals written to', target, 'from', cache.name)
