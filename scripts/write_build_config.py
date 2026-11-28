"""Write deployment parameters to the runner temp directory, never stdout."""
import json
import os
import re
from pathlib import Path
from urllib.parse import urlparse

url=os.environ.get('PINGR_SUPABASE_URL','').strip()
key=os.environ.get('PINGR_SUPABASE_PUBLIC_KEY','').strip()
parsed=urlparse(url)
if not re.fullmatch(r'https://[a-z0-9-]+\.supabase\.co/?',url):
    raise SystemExit('Configure PINGR_SUPABASE_URL in repository Actions secrets.')
if not re.fullmatch(r'sb_publishable_[A-Za-z0-9_-]+',key) or key=='sb_publishable_example' or parsed.hostname=='your-project.supabase.co':
    raise SystemExit('Configure PINGR_SUPABASE_PUBLIC_KEY with a publishable client key, never an admin key.')
destination=Path(os.environ['RUNNER_TEMP'])/'pingr-build-config.json'
destination.write_text(json.dumps({'PINGR_SUPABASE_URL':url,'PINGR_SUPABASE_PUBLIC_KEY':key}))
try: destination.chmod(0o600)
except OSError: pass
with open(os.environ['GITHUB_ENV'],'a') as out: out.write('PINGR_BUILD_CONFIG='+str(destination)+'\n')
print('Build configuration prepared; parameter values are hidden.')
