#!/usr/bin/env bash
set -euo pipefail

SITE_URL="https://stock-cycle-keeper.lovable.app"
APP_NAME="دفتر المخزن"
APP_ID="com.ahmedtarek.daftaralmakhzan"

node -v; npm -v; java -version 2>&1 | head -2

npm init -y >/dev/null 2>&1
npm i --no-audit --no-fund @capacitor/core@6 @capacitor/cli@6 @capacitor/android@6 sharp@0.33.5

mkdir -p www
printf '%s' '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>دفتر المخزن</title></head><body style="background:#f7f4ec"></body></html>' > www/index.html

npx cap init "$APP_NAME" "$APP_ID" --web-dir www

node -e '
const fs=require("fs");
const c=JSON.parse(fs.readFileSync("capacitor.config.json","utf8"));
c.appName="دفتر المخزن";
c.appId="com.ahmedtarek.daftaralmakhzan";
c.server={url:"https://stock-cycle-keeper.lovable.app",androidScheme:"https",cleartext:false};
c.android={allowMixedContent:false,overrideUserAgent:"Mozilla/5.0 (Linux; Android 13; Pixel 6) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/121.0.0.0 Mobile Safari/537.36"};
fs.writeFileSync("capacitor.config.json",JSON.stringify(c,null,2));
'

npx cap add android
npx cap sync android

echo "== icon =="
curl -fsSL -o /tmp/icon.png "$SITE_URL/icon-512.png"
node -e '
const sharp=require("sharp"), fs=require("fs"), path=require("path");
const src="/tmp/icon.png";
const res="android/app/src/main/res";
const launcher={mdpi:48,hdpi:72,xhdpi:96,xxhdpi:144,xxxhdpi:192};
const fg={mdpi:108,hdpi:162,xhdpi:216,xxhdpi:324,xxxhdpi:432};
(async()=>{
  for(const dpi of Object.keys(launcher)){
    const sz=launcher[dpi];
    const dir=path.join(res,"mipmap-"+dpi);
    fs.mkdirSync(dir,{recursive:true});
    for(const n of ["ic_launcher.png","ic_launcher_round.png"]){
      await sharp(src).resize(sz,sz,{fit:"cover"}).png().toFile(path.join(dir,n));
    }
  }
  for(const dpi of Object.keys(fg)){
    const sz=fg[dpi];
    const dir=path.join(res,"mipmap-"+dpi);
    const inner=Math.round(sz*0.66);
    const buf=await sharp(src).resize(inner,inner,{fit:"cover"}).png().toBuffer();
    const pad=Math.round((sz-inner)/2);
    await sharp({create:{width:sz,height:sz,channels:4,background:{r:0,g:0,b:0,alpha:0}}})
      .composite([{input:buf,top:pad,left:pad}]).png()
      .toFile(path.join(dir,"ic_launcher_foreground.png"));
  }
  console.log("icons written");
})();
'
if [ -f android/app/src/main/res/values/ic_launcher_background.xml ]; then
  sed -i 's/#FFFFFF/#1F4D3A/gi' android/app/src/main/res/values/ic_launcher_background.xml
fi

echo "== build =="
cd android
chmod +x gradlew
./gradlew assembleDebug --no-daemon --stacktrace
cd ..

APK=android/app/build/outputs/apk/debug/app-debug.apk
ls -l "$APK"
BT=$(ls -d "${ANDROID_HOME:-/usr/local/lib/android/sdk}"/build-tools/* 2>/dev/null | sort -V | tail -1 || true)
if [ -n "${BT:-}" ] && [ -x "$BT/aapt2" ]; then
  echo "== badging =="
  "$BT/aapt2" dump badging "$APK" | head -8
fi

echo "== release =="
TAG="v1.0-${GITHUB_RUN_NUMBER:-1}"
gh release create "$TAG" "$APK" \
  --title "دفتر المخزن $TAG" \
  --notes "APK موقّع بمفتاح debug — يثبّت مباشرة على أندرويد. WebView حول الموقع الحي $SITE_URL" \
  --latest || echo "release step failed"
