package net.lycro.stremio.probe;

import android.app.*;
import android.content.Intent;
import android.os.*;
import android.view.*;
import android.widget.TextView;
import java.io.*;
import java.util.Collections;
import java.util.Map;
import java.lang.reflect.*;
import org.json.*;

/** Separate instrumentation package, never linked into the application. */
public final class TrackProbe extends Instrumentation {
    private String sidecar;
    private Activity activity;
    private Throwable error;
    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        sidecar=args.getString("sidecar");
        start();
    }
    interface Call { void run() throws Exception; }
    private void ui(Call call) throws Exception {
        runOnMainSync(() -> {
            try { call.run(); } catch(Throwable failed) { error=failed; }
        });
        if(error!=null) throw new Exception(error);
    }
    private static Object field(Object owner,String key) throws Exception {
        Field field=owner.getClass().getDeclaredField(key);
        field.setAccessible(true);
        return field.get(owner);
    }
    private static Object invoke(Object owner,String name,Class<?>[] types,Object...args) throws Exception {
        Method f=owner.getClass().getDeclaredMethod(name,types);
        f.setAccessible(true);
        return f.invoke(owner,args);
    }
    private static View find(View root,String query) { return find(root,query,false); }
    private static View find(View root,String query,boolean clickable) {
        if(!root.isShown()) return null;
        if((!clickable || root.isClickable()) && (query.contentEquals(String.valueOf(root.getContentDescription())) ||
                root instanceof TextView && ((TextView)root).getText().toString().contains(query))) return root;
        if(root instanceof ViewGroup) {
            ViewGroup group=(ViewGroup)root;
            for(int i=group.getChildCount()-1;i>=0;i--) {
                View v=find(group.getChildAt(i),query,clickable);
                if(v!=null) return v;
            }
        }
        return null;
    }
    private void expect(String query,boolean click) throws Exception {
        boolean[] found={false};
        for(int attempt=0;attempt<40;attempt++) {
            ui(() -> {
                View v=find(activity.getWindow().getDecorView(),query,click);
                if(v!=null) {
                    if(click && !v.performClick()) throw new Exception("Cannot select "+query);
                    found[0]=true;
                }
            });
            if(found[0]) { android.util.Log.i("TrackProbe","Verified "+query);return; }
            SystemClock.sleep(250);
        }
        throw new AssertionError("Missing "+query);
    }
    private File fixture(String name) throws IOException {
        File file=new File(getTargetContext().getCacheDir(),name);
        try(InputStream in=getContext().getAssets().open(name);OutputStream out=new FileOutputStream(file)) {
            byte[] buffer=new byte[4096];
            for(int n;(n=in.read(buffer))!=-1;) out.write(buffer,0,n);
        }
        return file;
    }
    // Exercise extraction, track selection, codec setup and presentation. Only a
    // small HEVC base layer is present, no enhancement layer or physical HDR display.
    private void verifyBaseLayer() throws Exception {
        File base=fixture("base.mp4");
        android.content.SharedPreferences prefs=(android.content.SharedPreferences)field(activity,"prefs");
        ui(() -> {
            prefs.edit().putInt("visionMode",1).apply();
            JSONObject title=new JSONObject("{type:'movie',name:'Base layer',id:'tt2',video:'tt2'}");
            invoke(activity,"playOffline",new Class[]{JSONObject.class,File.class},title,base);
        });
        boolean[] rendered={false};
        for(int i=0;i<40 && !rendered[0];i++) {
            SystemClock.sleep(250);
            ui(() -> {
                Object film=field(activity,"playing");
                if(!(Boolean)field(film,"firstFrame")) return;
                Object engine=field(film,"engine");
                Object format=getTargetContext().getClassLoader().loadClass("androidx.media3.exoplayer.ExoPlayer")
                        .getMethod("getVideoFormat").invoke(engine);
                String codecs=(String)format.getClass().getField("codecs").get(format);
                if(codecs==null || !codecs.startsWith("dvhe.07.")) throw new AssertionError("Wrong input codec "+codecs);
                android.util.Log.i("TrackProbe","Verified first frame for "+codecs+" via "+field(film,"decoder"));
                rendered[0]=true;
            });
        }
        if(!rendered[0]) throw new AssertionError("HEVC base layer never rendered");
        ui(() -> {
            activity.onBackPressed();
            prefs.edit().remove("visionMode").apply();
        });
    }
    private void verifyAudio(String language,int sampleRate) throws Exception {
        Class<?> player=getTargetContext().getClassLoader().loadClass("androidx.media3.exoplayer.ExoPlayer");
        Method format=player.getMethod("getAudioFormat");
        boolean[] ready={false};
        String[] actual={""};
        for(int i=0;i<60;i++) {
            SystemClock.sleep(150);
            ui(() -> {
                Object film=field(activity,"playing");
                Object value=format.invoke(field(film,"engine"));
                if(value==null) return;
                String tag=(String)value.getClass().getField("language").get(value);
                int hz=value.getClass().getField("sampleRate").getInt(value);
                actual[0]=tag+" "+hz+" Hz";
                String iso=java.util.Locale.forLanguageTag(language).getISO3Language();
                boolean match=language.equals(tag) || iso.equals(tag);
                ready[0]=match && hz==sampleRate && (Boolean)invoke(film,"isPlaying",new Class[0]);
            });
            if(ready[0]) {
                android.util.Log.i("TrackProbe","Decoder audio "+actual[0]);
                SystemClock.sleep(350);
                ui(() -> invoke(field(activity,"controls"),"reveal",new Class[0]));
                return;
            }
        }
        throw new AssertionError("Expected decoder "+language+" "+sampleRate+", got "+actual[0]);
    }
    private static View preview(View root) {
        if(!root.isShown()) return null;
        if(root.getClass().getSimpleName().equals("PreviewBox")) return root;
        if(root instanceof ViewGroup) {
            ViewGroup group=(ViewGroup)root;
            for(int i=group.getChildCount()-1;i>=0;i--) {
                View child=preview(group.getChildAt(i));
                if(child!=null) return child;
            }
        }
        return null;
    }
    private void animeTrailer() throws Exception {
        ui(() -> invoke(activity,"details",new Class[]{JSONObject.class},
                new JSONObject("{id:'tt12343534',type:'series',name:'Jujutsu Kaisen'}")));
        int[] height={0};
        for(int i=0;i<100 && height[0]==0;i++) {
            SystemClock.sleep(300);
            ui(() -> {
                View box=preview(activity.getWindow().getDecorView());
                if(box==null || ((View)field(box,"texture")).getAlpha()==0) return;
                android.media.MediaPlayer decoder=(android.media.MediaPlayer)field(box,"decoder");
                if(decoder!=null && decoder.isPlaying() && decoder.getCurrentPosition()>500)
                    height[0]=decoder.getVideoHeight();
            });
        }
        if(height[0]==0) throw new AssertionError("Missing Jujutsu Kaisen trailer");
        android.util.Log.i("TrackProbe","Jujutsu Kaisen playing at "+height[0]+"p");
        sendKeyDownUpSync(KeyEvent.KEYCODE_BACK);
        waitForIdleSync();
    }
    @Override public void onStart() {
        Bundle result=new Bundle();
        try {
            File file=fixture("tracks.mkv");
            File alternate=fixture("spanish.mkv");
            activity=startActivitySync(new Intent().setClassName(getTargetContext(),"net.lycro.stremio.tv.MainActivity")
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            // Query the actual Media3 version packaged in the APK, including Android codec profile constants.
            ClassLoader loader=getTargetContext().getClassLoader();
            Class<?> builder=loader.loadClass("androidx.media3.common.Format$Builder");
            Class<?> util=loader.loadClass("androidx.media3.exoplayer.mediacodec.MediaCodecUtil");
            Class<?> decoder=loader.loadClass("net.lycro.stremio.tv.CompatibleDecoder");
            Method convert=decoder.getDeclaredMethod("decoderFormat",loader.loadClass("androidx.media3.common.Format"),boolean.class,int.class);
            convert.setAccessible(true);
            for(String profile:new String[]{"dvhe.07.06","dvhe.08.06","dvhe.05.06"}) {
                Object format=builder.getConstructor().newInstance();
                builder.getMethod("setSampleMimeType",String.class).invoke(format,"video/dolby-vision");
                builder.getMethod("setWidth",int.class).invoke(format,3840);
                builder.getMethod("setHeight",int.class).invoke(format,2160);
                builder.getMethod("setCodecs",String.class).invoke(format,profile);
                Object track=builder.getMethod("build").invoke(format);
                Object mime=util.getMethod("getAlternativeCodecMimeType",track.getClass()).invoke(null,track);
                Object auto=convert.invoke(null,track,true,0);
                Object base=convert.invoke(null,track,true,1);
                String normal=(String)track.getClass().getField("sampleMimeType").get(auto);
                String forced=(String)track.getClass().getField("sampleMimeType").get(base);
                if("video/hevc".equals(normal)!=profile.startsWith("dvhe.07")
                        || "video/hevc".equals(forced)==profile.startsWith("dvhe.05")
                        || track.getClass().getField("width").getInt(base)!=3840
                        || track.getClass().getField("height").getInt(base)!=2160
                        || convert.invoke(null,track,true,2)!=track) throw new AssertionError("Unexpected codec "+profile+" "+normal+" "+forced);
                android.util.Log.i("TrackProbe","Verified "+profile+" stock fallback "+mime+", automatic "+normal+", forced "+forced);
            }
            ui(() -> {
                JSONArray installed=(JSONArray)field(activity,"addons");
                installed.put(new JSONObject("{transportUrl:'https://example.invalid/config/manifest.json',manifest:{id:'trakt',name:'Trakt',catalogs:[{type:'trakt',id:'trakt_list:viewer:42',name:'My custom list'}]}}"));
                invoke(activity,"loadExtraRows",new Class[0]);
            });
            expect("My custom list",false);
            animeTrailer();
            verifyBaseLayer();
            ui(() -> {
                JSONObject title=new JSONObject("{type:'movie',name:'Track check',id:'tt1',video:'tt1'}");
                invoke(activity,"playOffline",new Class[]{JSONObject.class,File.class},title,file);
                Object panel=field(field(activity,"controls"),"tracks");
                JSONArray files=new JSONArray().put(new JSONObject().put("url",sidecar).put("lang","fr").put("sdh",true));
                for(int i=0;i<28;i++) files.put(new JSONObject().put("url",sidecar+"?n="+i).put("lang","eng")
                        .put("title","Version "+i).put("forced",i==0));
                invoke(panel,"search",new Class[]{JSONArray.class,Map.class},files,Collections.emptyMap());
            });
            expect("Audio tracks",true);
            expect("Korean",true);
            expect("Commentary",false);
            sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_DOWN);
            sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_CENTER);
            verifyAudio("ko",44100);
            expect("Audio tracks",true);
            expect("✓  Korean",true);
            expect("✓  2",false);
            expect("1    AAC",true);
            verifyAudio("ko",22050);
            expect("Audio tracks",true);
            expect("✓  Korean",false);
            expect("English",true);
            expect("Embedded",true);
            verifyAudio("en",22050);
            expect("Subtitles",true);
            expect("English",true);
            expect("Forced",false);
            waitForIdleSync();
            for(int i=0;i<18;i++) {
                sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_DOWN);
                ui(() -> {
                    View target=activity.getCurrentFocus();
                    android.graphics.Rect visible=new android.graphics.Rect();
                    if(target!=null) target.getGlobalVisibleRect(visible);
                    android.util.Log.i("TrackProbe","Subtitle focus "+(target instanceof TextView?
                            ((TextView)target).getText()+" height "+target.getHeight():target)+" visible "+visible);
                });
            }
            waitForIdleSync();
            ui(() -> {
                android.graphics.Rect visible=new android.graphics.Rect();
                View target=activity.getCurrentFocus();
                if(!(target instanceof TextView) || !((TextView)target).getText().toString().contains("Version 17")
                        || !target.getGlobalVisibleRect(visible) || visible.height()<target.getHeight()-1)
                    throw new AssertionError("Expected Version 17 in full view, got "+target+" "+visible);
            });
            expect("Embedded",true);
            expect("Embedded caption check",false);
            expect("Subtitles",true);
            expect("Secondary captions",true);
            expect("French",true);
            expect("SDH   ·   Stream",true);
            expect("External caption check",false);
            expect("Embedded caption check",false);
            expect("Subtitles",true);
            expect("Off",true);
            SystemClock.sleep(1000);
            ui(() -> {
                View root=activity.getWindow().getDecorView();
                if(find(root,"External caption check")!=null || find(root,"Embedded caption check")!=null)
                    throw new AssertionError("Subtitles still visible");
                Object film=field(activity,"playing");
                if(!(Boolean)invoke(film,"isPlaying",new Class[0])) throw new AssertionError("Playback stalled");
            });
            int[] before={0};
            ui(() -> {
                Object film=field(activity,"playing");
                before[0]=(Integer)invoke(film,"getCurrentPosition",new Class[0]);
                invoke(film,"audioSource",new Class[]{android.net.Uri.class},android.net.Uri.fromFile(alternate));
            });
            SystemClock.sleep(2000);
            ui(() -> {
                Object film=field(activity,"playing");
                if(!(Boolean)invoke(film,"alternateAudio",new Class[0]) || !(Boolean)field(film,"firstFrame") ||
                        (Integer)invoke(film,"getCurrentPosition",new Class[0])<=before[0]) throw new AssertionError("Alternate audio stalled video");
                invoke(field(activity,"controls"),"reveal",new Class[0]);
            });
            // The language picker opens automatically once the new audio source is ready.
            expect("Spanish",false);
            expect("French",true);
            expect("Alternate",true);
            verifyAudio("fr",44100);
            expect("Audio tracks",true);
            expect("✓  French",false);
            expect("Spanish",true);
            expect("Alternate",true);
            verifyAudio("es",22050);
            expect("Audio tracks",true);
            expect("✓  Spanish",false);
            expect("Restore original stream audio",true);
            SystemClock.sleep(1800);
            ui(() -> invoke(field(activity,"controls"),"reveal",new Class[0]));
            expect("Audio tracks",true);
            expect("English",true);
            expect("Embedded",true);
            verifyAudio("en",22050);
            result.putString("check","TRACK_SWITCH_PASS");
            finish(Activity.RESULT_OK,result);
        } catch(Throwable failure) {
            android.util.Log.e("TrackProbe","Failed",failure);
            result.putString("failure",failure.toString());
            finish(Activity.RESULT_CANCELED,result);
        }
    }
}
