import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from sanitize_history import sanitize,authors,leaked,git

class HistoryTest(unittest.TestCase):
    def test_redaction_preserves_authors_dates_trailers_empty_commits_and_current_tree(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);repo=root/'repo';repo.mkdir()
            subprocess.run(['git','init','--initial-branch=main',str(repo)],check=True,stdout=subprocess.PIPE)
            subprocess.run(['git','-C',str(repo),'config','user.name','Test Owner'],check=True)
            subprocess.run(['git','-C',str(repo),'config','user.email','owner@example.invalid'],check=True)
            url='https://sampleprojectref.supabase.co';key='sb_publishable_testingOnly'
            (repo/'config.txt').write_text(url+'\n'+key)
            subprocess.run(['git','-C',str(repo),'add','.'],check=True)
            subprocess.run(['git','-C',str(repo),'commit','-m','Initial\n\nCo-authored-by: ChatGPT (OpenAI) <test@example.invalid>'],check=True,stdout=subprocess.PIPE)
            subprocess.run(['git','-C',str(repo),'commit','--allow-empty','-m','Keep this empty commit'],check=True,stdout=subprocess.PIPE)
            (repo/'config.txt').write_text('Build parameters supplied by the environment')
            subprocess.run(['git','-C',str(repo),'add','.'],check=True)
            subprocess.run(['git','-C',str(repo),'commit','-m','Clean current source'],check=True,stdout=subprocess.PIPE)
            before=authors(repo);tree=git(repo,'rev-parse','HEAD^{tree}');count=git(repo,'rev-list','--count','HEAD')
            self.assertTrue(leaked(repo,[url.encode(),key.encode()]))
            new=sanitize(repo,(url,key),root)
            self.assertEqual(len(new),40);self.assertFalse(leaked(repo,[url.encode(),key.encode()]))
            self.assertEqual(before,authors(repo));self.assertEqual(tree,git(repo,'rev-parse','HEAD^{tree}'))
            self.assertEqual(count,git(repo,'rev-list','--count','HEAD'))
    def test_refuses_to_change_current_build_source(self):
        with tempfile.TemporaryDirectory() as directory:
            repo=Path(directory)/'repo';repo.mkdir()
            subprocess.run(['git','init',str(repo)],check=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
            subprocess.run(['git','-C',str(repo),'config','user.name','Test'],check=True)
            subprocess.run(['git','-C',str(repo),'config','user.email','test@example.invalid'],check=True)
            (repo/'config.txt').write_text('https://sampleprojectref.supabase.co')
            subprocess.run(['git','-C',str(repo),'add','.'],check=True)
            subprocess.run(['git','-C',str(repo),'commit','-m','Unclean'],check=True,stdout=subprocess.PIPE)
            original=git(repo,'rev-parse','HEAD')
            with self.assertRaisesRegex(RuntimeError,'Current source'):
                sanitize(repo,('https://sampleprojectref.supabase.co','sb_publishable_testingOnly'),Path(directory))
            self.assertEqual(original,git(repo,'rev-parse','HEAD'))

if __name__=='__main__':unittest.main()
