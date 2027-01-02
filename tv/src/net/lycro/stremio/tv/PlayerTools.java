package net.lycro.stremio.tv;

import android.app.PictureInPictureParams;
import android.content.*;
import android.graphics.Bitmap;
import android.media.MediaRouter;
import android.os.*;
import android.view.*;
import android.widget.ImageView;
import androidx.media3.common.*;
import java.io.*;

final class PlayerTools {
    final TVControls controls;
    final FilmSurface video;
    final MainActivity app;
    private Bitmap capture;
    private boolean full=true;

    PlayerTools(TVControls c) { controls=c;video=c.video;app=c.app; }
    private TrackPanel.Menu menu() { return controls.tracks.new Menu(); }
    private void message(String title,String body) {
        new Sheet.Builder(app).setTitle(title).setMessage(body).setPositiveButton("Done",null).show();
    }
    void title() {
        if(controls.trailer || app.currentTitle==null) { info();return; }
        org.json.JSONObject t=app.currentTitle;
        String overview=Catalog.date(t)+"    "+Catalog.text(t,"runtime")+"\n"+Catalog.titles(t,"genres")+"\n\n"+Catalog.text(t,"description");
        String score=Catalog.text(t,"imdbRating");
        message(t.optString("name"),score.isEmpty()?overview:"IMDb   "+score+"\n"+overview);
    }
    private void info() {
        Format v=video.engine.getVideoFormat(),a=video.engine.getAudioFormat();
        StringBuilder s=new StringBuilder();
        if(v!=null) {
            s.append(v.width+" × "+v.height+"   "+(v.frameRate>0?Math.round(v.frameRate)+" fps":"")+"\n"+v.sampleMimeType);
            if(v.codecs!=null) s.append("   "+v.codecs);
            if(v.containerMimeType!=null) s.append("   "+v.containerMimeType);
            if(v.bitrate>0) s.append("   "+v.bitrate/1000+" kb/s");
            if(v.colorInfo!=null) s.append("\n"+v.colorInfo);
        }
        if(a!=null) s.append("\n"+a.sampleMimeType+"    "+a.channelCount+" channels    "+a.sampleRate+" Hz");
        s.append("\nDecoder   "+video.decoder+"\nBuffered   "+TVPlayback.time((int)video.engine.getTotalBufferedDuration()));
        androidx.media3.exoplayer.DecoderCounters counters=video.engine.getVideoDecoderCounters();
        if(counters!=null) s.append("\nFrames   "+counters.renderedOutputBufferCount+" rendered    "+counters.droppedBufferCount+" dropped");
        message("Playback information",s.toString());
    }
    void volume() {
        TrackPanel.Menu m=menu();
        for(int i=0;i<=100;i+=5) {
            int v=i;
            m.add((v==controls.getLevel()?"✓   ":"")+v+"%",() -> controls.changeVolume(v));
        }
        m.show("Volume");
    }
    void cast() {
        MediaRouter router=(MediaRouter)app.getSystemService(Context.MEDIA_ROUTER_SERVICE);
        TrackPanel.Menu m=menu();
        final int types=MediaRouter.ROUTE_TYPE_LIVE_VIDEO|MediaRouter.ROUTE_TYPE_LIVE_AUDIO;
        for(int i=0;i<router.getRouteCount();i++) {
            MediaRouter.RouteInfo route=router.getRouteAt(i);
            if(!route.isEnabled() || (route.getSupportedTypes()&types)==0) continue;
            m.add((router.getSelectedRoute(types)==route?"✓  ":"")+route.getName(),() -> {
                try { router.selectRoute(types,route); }
                catch(RuntimeException unavailable) { app.toast("Output unavailable."); }
            });
        }
        m.show("Cast   ·   Available device outputs");
    }
    void picture() {
        TrackPanel.Menu m=menu();
        if(!controls.trailer) m.add("Upscaling   ·   "+FilmSurface.FILTERS[video.filter],() ->
            new Sheet.Builder(app).setTitle("Upscaling")
                .setMessage("Lanczos uses the GPU and restarts the stream at this position. Choose direct output on slower devices.")
                .setSingleChoiceItems(FilmSurface.FILTERS,video.filter,(d,i) -> {
                    if(i!=video.filter) app.restartWithFilter(i);
                }).show());
        if(!controls.trailer) m.add("Dolby Vision   ·   "+VideoPolicy.MODES[video.mode()],() ->
            new Sheet.Builder(app).setTitle("Dolby Vision")
                .setMessage("Black screen with sound? Try the HEVC base layer for compatible profile 7 and 8 files. Other profiles need a compatible stream.")
                .setSingleChoiceItems(VideoPolicy.MODES,video.mode(),(d,i) -> {
                    if(controls.remember()) controls.prefs.edit().putInt("visionMode",i).apply();
                    video.mode(i);
                }).show());
        m.add("Automatic quality",() -> video.engine.setTrackSelectionParameters(video.engine.getTrackSelectionParameters()
                .buildUpon().clearOverridesOfType(C.TRACK_TYPE_VIDEO).clearVideoSizeConstraints().build()));
        for(Tracks.Group group:video.engine.getCurrentTracks().getGroups()) {
            if(group.getType()!=C.TRACK_TYPE_VIDEO) continue;
            for(int i=0;i<group.length;i++) {
                if(!group.isTrackSupported(i)) continue;
                int index=i;
                Format format=group.getTrackFormat(i);
                String label=format.height>0?format.height+"p":"Source";
                if(format.bitrate>0) label+="    "+(format.bitrate/1000)+" kb/s";
                m.add((group.isTrackSelected(i)?"✓   ":"")+label,() -> {
                    if(video.engine.getCurrentTracks().getGroups().contains(group))
                        video.engine.setTrackSelectionParameters(video.engine.getTrackSelectionParameters().buildUpon()
                            .setOverrideForType(new TrackSelectionOverride(group.getMediaTrackGroup(),index)).build());
                });
            }
        }
        m.add("HDR   ·   Match source",() -> video.engine.setTrackSelectionParameters(video.engine.getTrackSelectionParameters().buildUpon()
                .clearOverridesOfType(C.TRACK_TYPE_VIDEO).setPreferredVideoMimeTypes().build()));
        m.add("Prefer SDR",() -> {
            for(Tracks.Group group:video.engine.getCurrentTracks().getGroups()) {
                if(group.getType()!=C.TRACK_TYPE_VIDEO) continue;
                for(int i=0;i<group.length;i++) {
                    Format f=group.getTrackFormat(i);
                    if(group.isTrackSupported(i) && !ColorInfo.isTransferHdr(f.colorInfo)) {
                        video.engine.setTrackSelectionParameters(video.engine.getTrackSelectionParameters().buildUpon()
                                .setOverrideForType(new TrackSelectionOverride(group.getMediaTrackGroup(),i)).build());
                        return;
                    }
                }
            }
            app.toast("No SDR variant. Choose another stream.");
        });
        if(!controls.trailer && Catalog.https(video.uri.toString())) m.add("Switch stream",app::changeSource);
        m.show("Picture and quality");
    }
    void fullscreen() {
        full=!full;
        android.widget.FrameLayout.LayoutParams bounds=(android.widget.FrameLayout.LayoutParams)video.getLayoutParams();
        int horizontal=full?0:app.dp(60);
        int vertical=full?0:app.dp(34);
        bounds.setMargins(horizontal,vertical,horizontal,vertical);
        video.setLayoutParams(bounds);
        controls.fullscreenIcon(full);
    }
    private void pip() {
        if(Build.VERSION.SDK_INT>=26 && app.getPackageManager().hasSystemFeature("android.software.picture_in_picture")) {
            try {
                if(app.enterPictureInPictureMode(new PictureInPictureParams.Builder().build())) { controls.hide();return; }
            } catch(RuntimeException ignored) {}
        }
        app.toast("Picture in picture is unavailable on this TV.");
    }
    private void capture() {
        if(Build.VERSION.SDK_INT<24 || video.surface.getWidth()==0 || !video.surface.getHolder().getSurface().isValid()) {
            app.toast("Frame capture unavailable.");return;
        }
        int width=Math.min(1920,video.surface.getWidth());
        int height=Math.max(1,Math.min(1080,width*video.surface.getHeight()/video.surface.getWidth()));
        Bitmap frame=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        try {
            PixelCopy.request(video.surface,frame,result -> {
                if(video.released) return;
                if(result!=PixelCopy.SUCCESS) { app.toast("Frame could not be captured.");return; }
                capture=frame;
                app.io.execute(() -> {
                    File file=new File(app.getFilesDir(),"frame-"+controls.prefs.getString("viewer","tv")+".png");
                    try(FileOutputStream out=new FileOutputStream(file)) {
                        frame.compress(Bitmap.CompressFormat.PNG,100,out);
                        app.runOnUiThread(() -> { if(!video.released) revealCapture(); });
                    } catch(Exception e) { app.runOnUiThread(() -> app.toast("Cannot save frame.")); }
                });
            },new Handler(Looper.getMainLooper()));
        } catch(IllegalArgumentException invalid) { app.toast("No frame available."); }
    }
    private void revealCapture() {
        if(capture==null) { app.toast("Capture a frame first.");return; }
        ImageView image=new ImageView(app);
        image.setImageBitmap(capture);
        image.setAdjustViewBounds(true);
        new Sheet.Builder(app).setTitle("Last capture").setView(image).setPositiveButton("Done",null).show();
    }
    private void sleep() {
        TrackPanel.Menu m=menu();
        m.add("Off",() -> { controls.sleepAt=0;controls.sleepEpisodes=0; });
        m.add("After this episode",() -> { controls.sleepAt=0;controls.sleepEpisodes=1; });
        if(controls.next!=null) m.add("After next episode",() -> { controls.sleepAt=0;controls.sleepEpisodes=2; });
        for(int n=15;n<=360;n+=15) {
            int minutes=n;
            m.add(minutes+" minutes",() -> {
                controls.sleepAt=SystemClock.elapsedRealtime()+minutes*60000L;
                controls.sleepEpisodes=0;
                app.toast("Pause in "+minutes+" minutes");
            });
        }
        m.show("Sleep timer");
    }
    private void copy(String value) {
        ClipboardManager clipboard=(ClipboardManager)app.getSystemService(Context.CLIPBOARD_SERVICE);
        ClipData data=ClipData.newPlainText("Stream",value);
        if(Build.VERSION.SDK_INT>=24) {
            PersistableBundle flags=new PersistableBundle();
            flags.putBoolean("android.content.extra.IS_SENSITIVE",true);
            data.getDescription().setExtras(flags);
        }
        clipboard.setPrimaryClip(data);
        app.toast("Copied. Stream links may contain account credentials.");
    }
    void more() {
        TrackPanel.Menu m=menu();
        m.add("Playback information",this::info);
        m.add("Sleep timer"+(controls.sleepAt>0?"   ·   "+Math.max(0,(controls.sleepAt-SystemClock.elapsedRealtime()+59999)/60000)+" min":""),this::sleep);
        m.add("Set A"+(controls.markA>=0?"    "+TVPlayback.time(controls.markA):""),() -> {
            controls.markA=video.getCurrentPosition();controls.markB=-1;
            app.toast("A    "+TVPlayback.time(controls.markA));
        });
        m.add("Set B"+(controls.markB>=0?"    "+TVPlayback.time(controls.markB):""),() -> {
            int ms=video.getCurrentPosition();
            if(controls.markA<0 || ms-controls.markA<250) app.toast("Set A at least 250 ms before B.");
            else { controls.markB=ms;video.seek(controls.markA,true); }
        });
        if(controls.markA>=0) m.add("Clear loop",() -> { controls.markA=-1;controls.markB=-1; });
        m.add("Picture in picture",this::pip);
        m.add("Capture frame",this::capture);
        m.add("Show last capture",this::revealCapture);
        String url=video.uri.toString();
        if(Catalog.https(url)) {
            if(!controls.trailer) {
                m.add("Switch stream",app::changeSource);
                m.add("Save video",() -> app.downloadVideo(url));
                m.add("Save subtitles",controls.tracks::save);
                if(app.hash.matches("[a-fA-F0-9]{40}")) m.add("Copy magnet",() -> copy("magnet:?xt=urn:btih:"+app.hash));
            }
            m.add("Copy stream link",() -> copy(url));
            m.add("External player",() -> {
                try {
                    video.pause();
                    app.startActivity(new Intent(Intent.ACTION_VIEW).setDataAndType(video.uri,"video/*"));
                } catch(RuntimeException missing) { app.toast("No external player available."); }
            });
        }
        m.show("Playback tools");
    }
}
