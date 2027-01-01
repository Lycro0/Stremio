package net.lycro.stremio.tv;

import android.graphics.Bitmap;
import android.media.MediaMetadataRetriever;
import android.os.Build;
import android.view.View;
import android.widget.ImageView;
import java.util.HashMap;

/** Optional frame probe independent of the active decoder. Never queue multiple reads on a stick. */
final class ScrubPreview extends ImageView {
    private final MainActivity app;
    private final FilmSurface video;
    private final boolean enabled;
    private boolean busy;
    private int requested=-1,shown=-1;
    private final Runnable probe=this::read;
    ScrubPreview(MainActivity app,FilmSurface media,boolean network) {
        super(app);
        this.app=app;
        video=media;
        enabled=Build.VERSION.SDK_INT>=27 && (network || "file".equals(video.uri.getScheme()));
        setVisibility(GONE);
        setScaleType(ScaleType.CENTER_CROP);
        setBackground(TVTheme.rounded(app,TVTheme.CARD,6,false));
        setClipToOutline(true);
    }
    void point(int ms,float x,float y) {
        if(!enabled || ms<0) return;
        int width=app.dp(152);
        setX(Math.min(video.getWidth()-width,Math.max(0,x-width/2)));
        setY(Math.max(0,y-app.dp(92)));
        if(requested==ms) return;
        requested=ms;
        removeCallbacks(probe);
        if(!busy) postDelayed(probe,240);
    }
    private void read() {
        if(!isAttachedToWindow() || video.released || busy || requested<0 || shown==requested) return;
        int ms=requested;
        busy=true;
        app.io.execute(() -> {
            Bitmap frame=null;
            MediaMetadataRetriever reader=null;
            try {
                reader=new MediaMetadataRetriever();
                if("file".equals(video.uri.getScheme())) reader.setDataSource(video.uri.getPath());
                else reader.setDataSource(video.uri.toString(),new HashMap<String,String>());
                frame=reader.getScaledFrameAtTime(ms*1000L,MediaMetadataRetriever.OPTION_CLOSEST_SYNC,304,171);
            } catch(Exception unsupported) {
                // The clock is still available on non-indexed streams.
            } finally {
                try {
                    if(reader!=null) {
                        if(Build.VERSION.SDK_INT>=29) reader.close();
                        else reader.release();
                    }
                } catch(Exception ignored) {}
            }
            Bitmap image=frame;
            app.runOnUiThread(() -> {
                busy=false;
                if(video.released || requested<0 || !isAttachedToWindow()) return;
                if(ms!=requested) { postDelayed(probe,240);return; }
                if(image!=null) {
                    shown=ms;
                    setImageBitmap(image);
                    setVisibility(VISIBLE);
                }
            });
        });
    }
    void reset() {
        requested=-1;
        shown=-1;
        removeCallbacks(probe);
        setImageDrawable(null);
        setVisibility(View.GONE);
    }
    @Override protected void onDetachedFromWindow() { reset();super.onDetachedFromWindow(); }
}
