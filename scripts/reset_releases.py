"""Remove retired Pingr releases/tags only after verified build + history cleanup."""
import json
import os
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import Request,urlopen

REPO='urbanowner1/Pingr'

def api(method,path):
    request=Request('https://api.github.com/repos/'+REPO+path,method=method,headers={
        'Authorization':'Bearer '+os.environ['GH_TOKEN'],'Accept':'application/vnd.github+json',
        'X-GitHub-Api-Version':'2022-11-28',
    })
    try:
        with urlopen(request,timeout=30) as response:
            body=response.read()
            return json.loads(body) if body else None
    except HTTPError as error:
        if method=='DELETE' and error.code==404:return None
        if method=='GET' and path.startswith('/git/matching-refs/tags') and error.code==404:return []
        raise RuntimeError('GitHub '+method+' '+path+' failed with '+str(error.code)) from None

def items(path,key=None):
    result=[];page=1
    while True:
        sep='&' if '?' in path else '?'
        data=api('GET',path+sep+'per_page=100&page='+str(page))
        batch=data[key] if key else data
        result.extend(batch)
        if len(batch)<100:return result
        page+=1

def guard():
    if os.environ.get('PINGR_APPROVED_RESET')!='1' or os.environ.get('GITHUB_REPOSITORY')!=REPO:
        raise RuntimeError('First-release cleanup is not approved')
    revision=os.environ['PINGR_RELEASE_COMMIT']
    if api('GET','/git/ref/heads/main')['object']['sha']!=revision:
        raise RuntimeError('main changed; retired versions were not deleted')
    return revision

def main():
    revision=guard()
    if os.environ.get('PINGR_CLEANUP_RUNS_ONLY')=='1':
        current=int(os.environ['GITHUB_RUN_ID'])
        retired=[r for r in items('/actions/runs',key='workflow_runs') if r['id']!=current and r['status']=='completed']
        for run in retired:api('DELETE','/actions/runs/'+str(run['id']))
        print('Removed',len(retired),'retired workflow runs and their artifacts.')
        return
    releases=items('/releases')
    kept=0
    for release in releases:
        if release['tag_name']=='v1.0.0' and release['target_commitish']==revision:kept+=1;continue
        api('DELETE','/releases/'+str(release['id']))
    tags=api('GET','/git/matching-refs/tags/')
    removed=0
    for tag in tags:
        if tag['ref']=='refs/tags/v1.0.0' and tag['object']['sha']==revision:continue
        api('DELETE','/git/refs/'+quote(tag['ref'].removeprefix('refs/'),safe='/'))
        removed+=1
    print('Removed',len(releases)-kept,'retired releases and',removed,'retired tags.')

if __name__=='__main__':main()
