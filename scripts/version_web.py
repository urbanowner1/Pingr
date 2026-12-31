"""Version compiled Flutter JS and bootstrap by content, leaving old URL aliases.

Flutter 3.32 generates unversioned entrypoints and a legacy service worker.
Run after flutter build web --pwa-strategy=none; publish the complete output.
"""
from pathlib import Path
import hashlib
import sys

LEGACY_WORKER = b"""// Retire only old Flutter app caches on this origin. No navigation or reload.
self.addEventListener('install', event => {
  event.waitUntil(self.skipWaiting());
});
self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    await Promise.all(['flutter-app-cache', 'flutter-temp-cache',
      'flutter-app-manifest'].map(name => caches.delete(name)));
    await self.clients.claim();
    await self.registration.unregister();
  })());
});
// Intentionally no fetch handler. All requests go directly to the network.
"""

def content_hash(data):
    return hashlib.sha256(data).hexdigest()[:16]


def version_files(index, bootstrap, main):
    """Pure transformation; fail the build if Flutter's template has changed."""
    index_token = b'src="flutter_bootstrap.js"'
    if index.count(index_token) != 1 or b'main.dart.js' not in bootstrap:
        raise ValueError('Unexpected Flutter web build output')
    main_name = 'main.dart.' + content_hash(main) + '.js'
    new_bootstrap = bootstrap.replace(b'main.dart.js', main_name.encode())
    bootstrap_name = 'flutter_bootstrap.' + content_hash(new_bootstrap) + '.js'
    new_index = index.replace(index_token, b'src="' + bootstrap_name.encode() + b'"')
    return {
        'index.html': new_index,
        'flutter_bootstrap.js': new_bootstrap,  # legacy cached HTML alias
        bootstrap_name: new_bootstrap,
        main_name: main,
        'flutter_service_worker.js': LEGACY_WORKER,
    }


def main():
    directory = Path(sys.argv[1] if len(sys.argv) > 1 else 'build/web')
    files = version_files(
        (directory / 'index.html').read_bytes(),
        (directory / 'flutter_bootstrap.js').read_bytes(),
        (directory / 'main.dart.js').read_bytes(),
    )
    for name, content in files.items():
        (directory / name).write_bytes(content)
    print('Versioned Flutter web entrypoints:', ', '.join(files))


if __name__ == '__main__':
    main()
