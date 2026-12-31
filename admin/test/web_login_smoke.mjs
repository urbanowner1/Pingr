// Renders the compiled LOGIN ONLY on loopback with the real production CSP.
// All off-origin network requests are blocked, no fields are filled,
// no credentials, tokens, cookies or authenticated screenshots are used.
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {createRequire} from 'node:module';
import {readFile,mkdir} from 'node:fs/promises';
import {resolve,join,extname,sep} from 'node:path';

const require=createRequire(import.meta.url);
const deps=join(process.env.RUNNER_TEMP,'pingr-admin-browser','node_modules');
const {chromium}=require(join(deps,'playwright-core'));
const {PNG}=require(join(deps,'pngjs'));
const root=resolve('admin/build/web');
const preview=resolve(process.env.RUNNER_TEMP,'pingr-admin-login-preview');
await mkdir(preview,{recursive:true});
const config=JSON.parse(await readFile(process.env.PINGR_BUILD_CONFIG,'utf8'));
const project=new URL(config.PINGR_SUPABASE_URL);
assert.match(project.origin,/^https:\/\/[a-z0-9-]+\.supabase\.co$/);
const csp="default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self' "+project.origin+" wss://"+project.hostname+"; worker-src 'self' blob:; manifest-src 'self'; base-uri 'self'; form-action 'none'; object-src 'none'; frame-ancestors 'none'";
const manifest=JSON.parse(await readFile(join(root,'assets/FontManifest.json'),'utf8'));
const inter=manifest.find(f=>f.family==='Inter');
assert(inter?.fonts.some(f=>f.asset==='assets/fonts/Inter.ttf'),'Inter not registered in web FontManifest');
assert((await readFile(join(root,'assets/assets/fonts/Inter.ttf'))).length>100000,'Local font missing');
assert((await readFile(join(root,'assets/assets/fonts/OFL.txt'))).length>1000,'Font license missing');
const mime={'.html':'text/html; charset=utf-8','.js':'application/javascript','.mjs':'application/javascript',
  '.json':'application/json','.css':'text/css','.wasm':'application/wasm',
  '.ttf':'font/ttf','.otf':'font/otf','.png':'image/png','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const server=createServer(async(req,res)=>{
  try{
    const pathname=decodeURIComponent(new URL(req.url,'http://127.0.0.1').pathname);
    const path=resolve(root,'.'+(pathname==='/'?'/index.html':pathname));
    if(!path.startsWith(root+sep)) {res.writeHead(404);res.end();return;}
    const contents=await readFile(path);
    res.writeHead(200,{'Content-Type':mime[extname(path)]??'application/octet-stream',
      'Cache-Control':'no-store','Content-Security-Policy':csp,'X-Content-Type-Options':'nosniff'});
    res.end(contents);
  }catch{res.writeHead(404);res.end();}
});
await new Promise(r=>server.listen(0,'127.0.0.1',r));
const origin='http://127.0.0.1:'+server.address().port;
function brightPixels(png,roi){
  const [left,top,right,bottom]=roi.map((n,i)=>Math.floor(n*(i%2===0?png.width:png.height)));
  let count=0;
  for(let y=top;y<bottom;y++)for(let x=left;x<right;x++){
    const i=4*(y*png.width+x);
    // Light text only (neither dark blue panels nor solid blue button).
    if(png.data[i]>145&&png.data[i+1]>145&&png.data[i+2]>145)count++;
  }
  return count;
}
let browser;
try{
  browser=await chromium.launch({executablePath:process.env.CHROME_BIN??'/usr/bin/google-chrome',
    headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--use-angle=swiftshader','--enable-unsafe-swiftshader']});
  for(const viewport of [{width:1280,height:900},{width:390,height:844}]){
    const context=await browser.newContext({viewport,deviceScaleFactor:1,serviceWorkers:'block'});
    // Absolute block on external requests. Even if a bug attempted a login
    // or font CDN access, this test never reaches the actual service.
    await context.route('**/*',route=>{
      const url=new URL(route.request().url());
      return url.origin===origin?route.continue():route.abort();
    });
    const page=await context.newPage();
    let fontLoaded=false;
    page.on('response',response=>{
      if(new URL(response.url()).pathname.endsWith('/Inter.ttf')&&response.ok())fontLoaded=true;
    });
    await page.goto(origin+'/',{waitUntil:'load',timeout:30000});
    await page.waitForFunction(()=>!document.getElementById('loading')&&document.querySelector('flutter-view, flt-glass-pane')!==null,
        null,{timeout:60000});
    await page.waitForTimeout(900);
    const desktop=viewport.width>900;
    const dest=join(preview,desktop?'login-desktop.png':'login-mobile.png');
    await page.screenshot({path:dest});
    assert(fontLoaded,'Inter.ttf did not load from local origin');
    const png=PNG.sync.read(await readFile(dest));
    if(desktop){
      assert(brightPixels(png,[.15,.31,.50,.58])>250,'Cyrillic welcome text not visibly rendered');
      assert(brightPixels(png,[.63,.24,.87,.72])>180,'Form text not visibly rendered');
    }else{
      assert(brightPixels(png,[.31,.19,.88,.79])>170,'Mobile form text not visibly rendered');
    }
    await context.close();
    console.log('Login-only rendering verified: '+viewport.width+'×'+viewport.height);
  }
}finally{
  await browser?.close();
  server.close();
}
