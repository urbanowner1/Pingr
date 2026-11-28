"""One-time, user-approved redaction. Preserves authors, timestamps and trailers.

Executed only after both packages pass their checks. No project values are logged.
"""
from collections import Counter
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlparse


def git(repo,*args):
    return subprocess.check_output(['git','-C',str(repo),*args],stderr=subprocess.PIPE)


def authors(repo):
    fmt='%an%x00%ae%x00%at%x00%cn%x00%ce%x00%ct%x00%(trailers:key=Co-authored-by,valueonly)%x1e'
    return Counter(v.strip(b'\n') for v in git(repo,'log','--all','--format='+fmt).split(b'\x1e') if v.strip(b'\n'))


def leaked(repo,needles,head_only=False):
    if head_only:
        lines=git(repo,'ls-tree','-r','HEAD').splitlines()
        ids={line.split()[2] for line in lines if line.split()[1]==b'blob'}
    else:
        ids={line.split()[0] for line in git(repo,'rev-list','--objects','--all').splitlines()}
    process=subprocess.Popen(['git','-C',str(repo),'cat-file','--batch'],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
    found=False
    try:
        for oid in ids:
            process.stdin.write(oid+b'\n');process.stdin.flush()
            header=process.stdout.readline().split()
            if len(header)!=3: raise RuntimeError('Cannot inspect a git object')
            size=int(header[2]);data=process.stdout.read(size);process.stdout.read(1)
            if any(value in data for value in needles): found=True;break
    finally:
        process.stdin.close();process.stdout.close();process.wait()
    return found


def sanitize(repo,values,work):
    url,key=values
    host=urlparse(url).hostname
    if not host or not re.fullmatch(r'[a-z0-9-]+\.supabase\.co',host) or not re.fullmatch(r'sb_publishable_[A-Za-z0-9_-]+',key):
        raise RuntimeError('Invalid deployment parameters')
    replacements=[(url,'https://your-project.supabase.co'),(host,'your-project.supabase.co'),
                  (host.split('.')[0],'your-project'),(key,'sb_publishable_REDACTED')]
    needles=[v.encode() for v,_ in replacements]
    if leaked(repo,needles,head_only=True):
        raise RuntimeError('Current source must use build-time configuration before history is rewritten')
    before_authors=authors(repo)
    before_tree=git(repo,'rev-parse','HEAD^{tree}').strip()
    rules=Path(work)/'redactions.txt'
    rules.write_text('\n'.join('literal:'+old+'==>'+new for old,new in replacements)+'\n')
    rules.chmod(0o600)
    subprocess.run([sys.executable,'-m','git_filter_repo','--force','--replace-text',str(rules),
        '--replace-message',str(rules),'--prune-empty','never','--prune-degenerate','never'],cwd=repo,check=True,
        stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    if leaked(repo,needles): raise RuntimeError('Deployment parameters remain in reachable git objects')
    if before_authors!=authors(repo): raise RuntimeError('Authorship metadata changed')
    if before_tree!=git(repo,'rev-parse','HEAD^{tree}').strip(): raise RuntimeError('The tested current source tree changed')
    return git(repo,'rev-parse','HEAD').decode().strip()


def main():
    if os.environ.get('PINGR_APPROVED_RESET')!='1' or os.environ.get('GITHUB_REPOSITORY')!='urbanowner1/Pingr':
        raise SystemExit('This operation requires the approved Pingr first-release reset.')
    expected=os.environ['GITHUB_SHA']
    if not re.fullmatch('[0-9a-f]{40}',expected): raise SystemExit('Invalid source revision')
    url='https://github.com/urbanowner1/Pingr.git'
    with tempfile.TemporaryDirectory(prefix='pingr-redact-',dir=os.environ['RUNNER_TEMP']) as folder:
        work=Path(folder);repo=work/'history.git'
        askpass=work/'askpass.py'
        askpass.write_text("#!/usr/bin/env python3\nimport os,sys\nprint('x-access-token' if 'Username' in sys.argv[1] else os.environ['GH_TOKEN'])\n")
        askpass.chmod(0o700)
        os.environ['GIT_ASKPASS']=str(askpass)
        os.environ['GIT_TERMINAL_PROMPT']='0'
        remote=git(Path.cwd(),'ls-remote','--heads',url).decode().splitlines()
        heads={line.split()[1]:line.split()[0] for line in remote}
        if set(heads)!={'refs/heads/main'}: raise SystemExit('Unexpected branches; review them before rewriting history')
        subprocess.run(['git','init','--bare','--initial-branch=main',str(repo)],check=True,stdout=subprocess.PIPE)
        subprocess.run(['git','-C',str(repo),'fetch','--no-tags',url,expected+':refs/heads/main'],check=True,
            stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        new=sanitize(repo,(os.environ['PINGR_SUPABASE_URL'],os.environ['PINGR_SUPABASE_PUBLIC_KEY']),work)
        actual=heads['refs/heads/main']
        if actual==expected:
            subprocess.run(['git','-C',str(repo),'-c','credential.helper=','push','--atomic',
                '--force-with-lease=refs/heads/main:'+expected,url,'refs/heads/main:refs/heads/main'],check=True)
        elif actual!=new:
            raise SystemExit('main changed since the approved build; no branch was overwritten')
        verified=git(repo,'ls-remote','--heads',url,'main').decode().split()[0]
        if verified!=new: raise SystemExit('Cannot verify redacted history')
        with open(os.environ['GITHUB_ENV'],'a') as output: output.write('PINGR_RELEASE_COMMIT='+new+'\n')
        print('Reachable history is clean. Current source, authors, timestamps and co-authors preserved.')
        print('Release revision:',new)

if __name__=='__main__':main()
