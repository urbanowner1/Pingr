import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

class BuildConfigTest(unittest.TestCase):
    def run_config(self,url,key):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder);environment=root/'environment'
            values={**os.environ,'RUNNER_TEMP':folder,'GITHUB_ENV':str(environment),
                'PINGR_SUPABASE_URL':url,'PINGR_SUPABASE_PUBLIC_KEY':key}
            result=subprocess.run([sys.executable,str(Path(__file__).with_name('write_build_config.py'))],env=values,capture_output=True,text=True)
            config=root/'pingr-build-config.json'
            return result,json.loads(config.read_text()) if config.exists() else None,environment.read_text() if environment.exists() else ''
    def test_parameters_are_written_only_to_the_private_runner_file(self):
        url='https://sampleprojectref.supabase.co';key='sb_publishable_testingOnly'
        result,data,environment=self.run_config(url,key)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(data,{'PINGR_SUPABASE_URL':url,'PINGR_SUPABASE_PUBLIC_KEY':key})
        self.assertNotIn(url,result.stdout);self.assertNotIn(key,result.stdout)
        self.assertNotIn(key,environment);self.assertIn('PINGR_BUILD_CONFIG=',environment)
    def test_privileged_keys_missing_values_and_foreign_urls_are_rejected(self):
        for url,key in [('', ''),('https://sampleprojectref.supabase.co','sb_secret_private'),
            ('https://sampleprojectref.supabase.co.evil.invalid','sb_publishable_example'),
            ('https://person:password@sampleprojectref.supabase.co','sb_publishable_example')]:
            result,data,_=self.run_config(url,key)
            self.assertNotEqual(result.returncode,0);self.assertIsNone(data)

if __name__=='__main__':unittest.main()
