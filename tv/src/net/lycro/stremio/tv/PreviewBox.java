package net.lycro.stremio.tv;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Rect;
import android.graphics.SurfaceTexture;
import android.media.MediaPlayer;
import android.os.SystemClock;
import android.view.Surface;
import android.view.TextureView;
import android.widget.FrameLayout;
import android.widget.ImageView;
import org.json.JSONObject;
import java.util.concurrent.ExecutorService;
import static net.lycro.stremio.tv.Catalog.*;

/** A single visible TV preview. The poster stays in front until MPX delivers a frame. */
final class PreviewBox extends FrameLayout implements TextureView.SurfaceTextureListener {
    interface Listener { void ready(Review review); }
    final ImageView art;
    private final TextureView texture;
    private final ExecutorService io;
    private final SharedPreferences prefs;
    private final boolean clip;
    private final Rect visible = new Rect();
    private MediaPlayer decoder;
    private Surface surface;
    private long selected;
    private boolean eligible, prepared, started, failed;
    private long opening;
    private boolean paused,retried;

    void togglePause() {
        if (!started || decoder==null) return;
        try {
            if (paused) decoder.start(); else decoder.pause();
            paused=!paused;
        } catch (RuntimeException ignored) {}
    }
    void seek(int delta) {
        if (!started || decoder==null) return;
        try { decoder.seekTo(Math.max(0,Math.min(decoder.getDuration()-500,decoder.getCurrentPosition()+delta))); }
        catch (RuntimeException ignored) {}
    }
    private Review info;
    private int generation;
    Runnable firstFrame, unavailable, completed;
    PreviewBox(Context context,ExecutorService io,SharedPreferences prefs,boolean clip) {
        super(context);
        this.io=io;
        this.prefs=prefs;
        this.clip=clip;
        art=new ImageView(context);
        art.setScaleType(ImageView.ScaleType.CENTER_CROP);
        addView(art,-1,-1);
        texture=new TextureView(context);
        texture.setOpaque(false);
        texture.setAlpha(0);
        texture.setSurfaceTextureListener(this);
        addView(texture,-1,-1);
    }
    void bind(JSONObject title,Listener onInfo) {
        stop();
        selected=SystemClock.uptimeMillis();
        int current=++generation;
        info=null;
        failed=retried=false;
        if (!prefs.getBoolean("reviews",true)) return;
        io.execute(() -> {
            try {
                Review review=review(title);
                post(() -> {
                    if (generation!=current) return;
                    info=review;
                    if (onInfo!=null) onInfo.ready(review);
                    refresh();
                });
            } catch (Exception ignored) {}
        });
    }
    void sound() {
        if (decoder==null) return;
        float volume=prefs.getBoolean("muted",false)?0:prefs.getInt("previewLevel",100)/100f;
        decoder.setVolume(volume,volume);
    }
    void playClip(Review clipInfo) {
        stop();
        generation++;
        info=clipInfo;
        failed=retried=false;
        selected=SystemClock.uptimeMillis();
        refresh();
    }
    private void stop() {
        texture.setAlpha(0);
        texture.setVisibility(VISIBLE);
        prepared=started=paused=false;
        if (decoder!=null) {
            decoder.release();
            decoder=null;
        }
        if (surface!=null) { surface.release(); surface=null; }
    }
    private void error() {
        // Retry once only before the first frame. Never restart a moving trailer.
        if(!retried && texture.getAlpha()==0 && info!=null && !info.fallback.isEmpty()) {
            retried=true;
            stop();
            post(poll);
            return;
        }
        failed=true;
        stop();
        if (unavailable!=null && isAttachedToWindow()) unavailable.run();
    }
    private final Runnable poll=() -> refresh();
    private void refresh() {
        removeCallbacks(poll);
        boolean show=isAttachedToWindow() && hasWindowFocus() && isShown() && getGlobalVisibleRect(visible)
                && visible.height()>=getHeight()/2 && (clip || prefs.getBoolean("autoplay",true));
        if (show!=eligible) {
            eligible=show;
            selected=SystemClock.uptimeMillis();
            if (!show) stop();
        }
        if (!isAttachedToWindow()) return;
        postDelayed(poll,200);
        if (!eligible || failed || info==null || info.trailer.isEmpty() || !texture.isAvailable()) return;
        if (decoder!=null && texture.getAlpha()==0 && SystemClock.uptimeMillis()-opening>(clip?6500:10000)) {
            error();
            return;
        }
        if (decoder==null) {
            opening=SystemClock.uptimeMillis();
            try {
                MediaPlayer player=new MediaPlayer();
                decoder=player;
                surface=new Surface(texture.getSurfaceTexture());
                player.setSurface(surface);
                player.setVolume(0,0);
                player.setLooping(false);
                player.setOnErrorListener((mp,what,extra) -> { if (mp==decoder) {
                    android.util.Log.w("StremioPreview","Player failed "+what+"/"+extra);
                    error();
                }
                return true; });
                player.setOnCompletionListener(mp -> {
                    if(mp!=decoder) return;
                    if(completed==null) { error();return; }
                    if(prefs.getBoolean("repeatClip",false)) { mp.seekTo(0);mp.start();return; }
                    info=null;
                    stop();
                    completed.run();
                });
                player.setOnVideoSizeChangedListener((mp,w,h) -> {
                    if (mp!=decoder || h<=0 || w<=0 || getHeight()==0) return;
                    float ratio=(float)w*getHeight()/(h*getWidth());
                    boolean fit=clip && !prefs.getBoolean("fill",false);
                    texture.setScaleX(fit?Math.min(1f,ratio):Math.max(1f,ratio));
                    texture.setScaleY(fit?Math.min(1f,1/ratio):Math.max(1f,1/ratio));
                });
                player.setOnPreparedListener(mp -> { if (mp==decoder) { prepared=true; refresh(); } });
                player.setOnInfoListener((mp,what,extra) -> {
                    if (mp==decoder && what==MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START) {
                        android.util.Log.i("StremioPreview",(clip?"Clip frame rendered":"Banner frame rendered")+" "+mp.getVideoWidth()+"x"+mp.getVideoHeight());
                        texture.setAlpha(1);
                        if (firstFrame!=null) firstFrame.run();
                    }
                    return false;
                });
                player.setDataSource(retried?info.fallback:info.trailer);
                player.prepareAsync();
            } catch (Exception e) { error(); }
        }
        if (prepared && !started && SystemClock.uptimeMillis()-selected >= (clip?0:5000)) {
            try { sound(); decoder.start(); started=true; }
            catch (RuntimeException e) { error(); }
        }
    }
    @Override protected void onAttachedToWindow() { super.onAttachedToWindow(); post(poll); }
    @Override protected void onDetachedFromWindow() {
        removeCallbacks(poll);
        eligible=false;
        stop();
        super.onDetachedFromWindow();
    }
    @Override public void onWindowFocusChanged(boolean focus) {
        super.onWindowFocusChanged(focus);
        if (!focus) { eligible=false; stop(); }
        else refresh();
    }
    public void onSurfaceTextureAvailable(SurfaceTexture t,int w,int h) { refresh(); }
    public void onSurfaceTextureSizeChanged(SurfaceTexture t,int w,int h) {}
    public boolean onSurfaceTextureDestroyed(SurfaceTexture t) { stop(); return true; }
    public void onSurfaceTextureUpdated(SurfaceTexture t) {}
}
