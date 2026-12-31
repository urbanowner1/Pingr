"""Offline regression for the web cache packaging step."""
import unittest
from version_web import version_files, LEGACY_WORKER

class VersionWebTest(unittest.TestCase):
    def setUp(self):
        self.html = b'<script src="flutter_bootstrap.js" async></script>'
        self.loader = b'_flutter.buildConfig = {"mainJsPath":"main.dart.js"}; _flutter.loader.load();'

    def test_change_main_changes_both_entrypoints(self):
        first = version_files(self.html, self.loader, b'first release')
        second = version_files(self.html, self.loader, b'second release')
        for files in [first, second]:
            main = next(name for name in files if name.startswith('main.dart.'))
            loader = next(name for name in files
                          if name.startswith('flutter_bootstrap.') and name != 'flutter_bootstrap.js')
            self.assertIn(main.encode(), files[loader])
            self.assertNotIn(b'"main.dart.js"', files[loader])
            self.assertIn(loader.encode(), files['index.html'])
            self.assertEqual(files['flutter_bootstrap.js'], files[loader])
        self.assertNotEqual(first['index.html'], second['index.html'])
        self.assertNotEqual(set(first), set(second))
        self.assertEqual(first, version_files(self.html, self.loader, b'first release'))

    def test_cleanup_worker_never_reloads_or_intercepts(self):
        self.assertIn(b'clients.claim()', LEGACY_WORKER)
        self.assertIn(b'registration.unregister()', LEGACY_WORKER)
        self.assertNotIn(b"addEventListener('fetch'", LEGACY_WORKER)
        self.assertNotIn(b'location.reload', LEGACY_WORKER)
        self.assertIn(b'flutter-app-cache', LEGACY_WORKER)
        self.assertNotIn(b'localStorage', LEGACY_WORKER)

    def test_template_mismatch_is_not_silently_published(self):
        with self.assertRaises(ValueError):
            version_files(b'<html></html>', self.loader, b'build')
        with self.assertRaises(ValueError):
            version_files(self.html, b'not the loader', b'build')

if __name__ == '__main__':
    unittest.main()
