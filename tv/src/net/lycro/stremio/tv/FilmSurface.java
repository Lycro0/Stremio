package net.lycro.stremio.tv;

import android.app.ActivityManager;
import android.content.*;
import android.os.*;
import android.view.*;
import android.widget.*;
import android.graphics.Color;
import androidx.media3.common.*;
import androidx.media3.common.text.*;
import androidx.media3.exoplayer.*;
import androidx.media3.exoplayer.audio.AudioRendererEventListener;
import androidx.media3.exoplayer.video.VideoRendererEventListener;
import androidx.media3.exoplayer.text.TextOutput;
import androidx.media3.exoplayer.metadata.MetadataOutput;
import androidx.media3.datasource.*;
import androidx.media3.exoplayer.source.*;

/** Hardware surface plus our own caption compositor. No controller or window is owned by the decoder. */
final class FilmSurface extends FrameLayout {
    final ExoPlayer engine;
    final SurfaceView surface;
    final android.net.Uri uri;
    static final String[] FILTERS={"Off · direct output","Lanczos · 720p","Lanczos · 1080p","Lanczos · display resolution"};
    int filter;
    private final TextView[] text=new TextView[2];
    private final ImageView bitmap;
    final Captions[] external=new Captions[2];
    final int[] delay=new int[2],size=new int[2],offset=new int[2];
    final String[] selected=new String[2];
    final int[] generation=new int[2];
    int style,scale;
    boolean released,ready,adjusting;
    String decoder="";
    private float ratio=16f/9;
    private final MainActivity app;
    private final Timing timing;
    static final String[] STYLES={"Shadow","Black panel","Yellow","High contrast"};
    static final String[] SIZES={"14","17","20","23","26","30","36","42"};
    static final String[] SCALES={"Fit","Fill","16:9","4:3","2.35:1"};
    static int aspect(SharedPreferences prefs) {
        return prefs.getInt("aspect",prefs.getBoolean("crop",false)?1:prefs.getBoolean("stretch",false)?2:0);
    }
    private final DefaultMediaSourceFactory factory;
    private android.net.Uri alternate;
    private int reopenAt,attempt;
    private boolean firstFrame,checkedAudio,reported,offerAudio;
    Runnable missingVideo,clipFinished;
    static final class Timing extends DefaultRenderersFactory {
        volatile int audioMs,subtitleMs,mode;
        @Override protected void buildVideoRenderers(Context c,int extension,
                androidx.media3.exoplayer.mediacodec.MediaCodecSelector selector,boolean fallback,Handler handler,
                VideoRendererEventListener listener,long join,java.util.ArrayList<Renderer> out) {
            out.add(new CompatibleDecoder(c,getCodecAdapterFactory(),selector,join,handler,listener,this));
        }
        Timing(Context context) { super(context);setEnableDecoderFallback(true); }
        @Override public Renderer[] createRenderers(Handler h,VideoRendererEventListener video,AudioRendererEventListener audio,
                                                     TextOutput text,MetadataOutput metadata) {
            Renderer[] all=super.createRenderers(h,video,audio,text,metadata);
            for(int i=0;i<all.length;i++) {
                final int type=all[i].getTrackType();
                if(type==C.TRACK_TYPE_VIDEO || type==C.TRACK_TYPE_TEXT) {
                    // Audio is the hardware clock. Offset video and caption presentation
                    // relative to it without seeking, draining or mutating audio packets.
                    all[i]=new ForwardingRenderer(all[i]) {
                        @Override public void render(long positionUs,long elapsedUs) throws ExoPlaybackException {
                            long offset=audioMs-(type==C.TRACK_TYPE_TEXT?subtitleMs:0);
                            super.render(positionUs+offset*1000L,elapsedUs);
                        }
                    };
                }
            }
            return all;
        }
    }
    FilmSurface(MainActivity app,SharedPreferences prefs,android.net.Uri uri,boolean trailer,String original) {
        super(app);
        this.app=app;
        this.uri=uri;
        filter=trailer?0:prefs.getInt("filter",0);
        setBackgroundColor(Color.BLACK);
        setFocusable(true);
        surface=new SurfaceView(app);
        surface.setFocusable(false);
        addView(surface,new LayoutParams(-1,-1,Gravity.CENTER));
        bitmap=new ImageView(app);
        bitmap.setScaleType(ImageView.ScaleType.FIT_CENTER);
        addView(bitmap,-1,-1);
        for(int i=0;i<2;i++) {
            text[i]=app.label("",20,Color.WHITE,true);
            text[i].setGravity(Gravity.CENTER);
            text[i].setMaxLines(5);
            text[i].setVisibility(GONE);
            text[i].setPadding(app.dp(7),0,app.dp(7),0);
            addView(text[i],new LayoutParams(-2,-2,Gravity.CENTER_HORIZONTAL|(i==0?Gravity.BOTTOM:Gravity.TOP)));
            size[i]=prefs.getInt("font"+i,i==0?2:1);
            offset[i]=prefs.getInt("offset"+i,7);
            delay[i]=0;
        }
        timing=new Timing(app);
        timing.mode=prefs.getInt("visionMode",0);
        style=prefs.getInt("captionStyle",0);
        scale=trailer?0:aspect(prefs);
        applyStyle();
        ActivityManager device=(ActivityManager)app.getSystemService(Context.ACTIVITY_SERVICE);
        boolean low=device.isLowRamDevice() || device.getMemoryClass()<=128;
        int mb=Math.min(low?20:56,Math.max(10,device.getMemoryClass()/5));
        DefaultLoadControl buffer=new DefaultLoadControl.Builder()
                .setBufferDurationsMs(low?12000:21000,low?32000:52000,1000,2800)
                .setTargetBufferBytes(mb*1024*1024).setPrioritizeTimeOverSizeThresholds(false).build();
        DefaultHttpDataSource.Factory http=new DefaultHttpDataSource.Factory().setConnectTimeoutMs(9000)
                .setReadTimeoutMs(20000).setUserAgent("StremioTV/5.1");
        factory=new DefaultMediaSourceFactory(new DefaultDataSource.Factory(app,http));
        engine=new ExoPlayer.Builder(app,timing).setLoadControl(buffer).setMediaSourceFactory(factory).build();
        engine.setAudioAttributes(AudioAttributes.DEFAULT,true);
        engine.setHandleAudioBecomingNoisy(true);
        engine.setSeekParameters(SeekParameters.CLOSEST_SYNC);
        engine.setVideoSurfaceView(surface);
        String audio=trailer?"":prefs.getString("soundtrack","");
        String lang=trailer?"off":prefs.getString("subtitles","off");
        TrackSelectionParameters.Builder tracks=engine.getTrackSelectionParameters().buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT,"off".equals(lang));
        if(!"off".equals(lang) && !lang.isEmpty()) tracks.setPreferredTextLanguage(lang);
        if(!trailer && prefs.getBoolean("original",true) && !original.isEmpty())
            tracks.setPreferredAudioLanguages(audio.isEmpty()?new String[]{original}:new String[]{original,audio});
        else if(!audio.isEmpty()) tracks.setPreferredAudioLanguage(audio);
        engine.setTrackSelectionParameters(tracks.build());
        engine.addListener(new Player.Listener() {
            @Override public void onRenderedFirstFrame() { firstFrame=true; }
            @Override public void onPositionDiscontinuity(Player.PositionInfo old,Player.PositionInfo now,int reason) {
                if(!released) {
                    refreshText();
                    if(!firstFrame) reopenAt=getCurrentPosition();
                }
            }
            @Override public void onPlaybackStateChanged(int state) {
                if(released || state!=Player.STATE_READY) return;
                if(alternate!=null && !checkedAudio) {
                    checkedAudio=true;
                    boolean selected=false;
                    int choices=0;
                    for(Tracks.Group g:engine.getCurrentTracks().getGroups()) {
                        if(g.getType()!=C.TRACK_TYPE_AUDIO) continue;
                        if(g.isSelected()) selected=true;
                        for(int i=0;i<g.length;i++) if(g.isTrackSupported(i,true)) choices++;
                    }
                    int id=attempt;
                    boolean open=offerAudio && choices>1;
                    offerAudio=false;
                    if(!selected) {
                        post(() -> { if(!released && id==attempt) restoreAudio(); });
                    } else if(open) {
                        // Ask once on an explicit source change, never on seek or rebuffer.
                        post(() -> {
                            if(released || id!=attempt || !hasWindowFocus() || !app.sheets.isEmpty()
                                    || app.controls==null || app.controls.video!=FilmSurface.this) return;
                            app.controls.reveal();
                            app.controls.tracks.tracks(true);
                        });
                    } else app.toast("Using alternate audio.");
                }
            }
            @Override public void onVideoSizeChanged(VideoSize v) {
                if(v.width>0 && v.height>0) { ratio=v.width*v.pixelWidthHeightRatio/v.height;resize(); }
            }
            @Override public void onCues(CueGroup group) {
                if(released || external[0]!=null) return;
                StringBuilder lines=new StringBuilder();
                bitmap.setImageDrawable(null);
                for(Cue cue:group.cues) {
                    if(cue.bitmap!=null) bitmap.setImageBitmap(cue.bitmap);
                    if(cue.text!=null) { if(lines.length()>0) lines.append('\n');lines.append(cue.text); }
                }
                caption(0,lines.toString());
            }
        });
        engine.addAnalyticsListener(new androidx.media3.exoplayer.analytics.AnalyticsListener() {
            @Override public void onVideoDecoderInitialized(EventTime time,String name,long at,long duration) { decoder=name; }
        });
    }
    void open(int resume) {
        if(filter>0) {
            int w=app.getResources().getDisplayMetrics().widthPixels;
            int h=app.getResources().getDisplayMetrics().heightPixels;
            int max=filter==1?720:filter==2?1080:h;
            engine.setVideoEffects(java.util.Collections.singletonList(
                androidx.media3.effect.LanczosResample.scaleToFit(Math.min(w,max*16/9),Math.min(h,max))));
        }
        prepare(resume);
        post(checkVideo);
    }
    private void prepare(int position) {
        int id=++attempt;
        reopenAt=Math.max(0,position);
        firstFrame=checkedAudio=reported=false;
        MediaSource original=factory.createMediaSource(MediaItem.fromUri(uri));
        if(alternate!=null) {
            java.util.Set<Integer> keep=new java.util.HashSet<>(java.util.Arrays.asList(C.TRACK_TYPE_VIDEO,C.TRACK_TYPE_TEXT,C.TRACK_TYPE_METADATA));
            MediaSource picture=new FilteringMediaSource(original,keep);
            MediaSource audio=new FilteringMediaSource(factory.createMediaSource(MediaItem.fromUri(alternate)),C.TRACK_TYPE_AUDIO);
            original=new MergingMediaSource(true,false,picture,audio);
            postDelayed(() -> {
                if(!released && attempt==id && alternate!=null && !checkedAudio) restoreAudio();
            },20000);
        }
        engine.setMediaSource(original,reopenAt);
        engine.prepare();
    }
    boolean alternateAudio() { return alternate!=null; }
    void audioSource(android.net.Uri next) {
        int position=engine.getPlaybackState()==Player.STATE_READY?getCurrentPosition():Math.max(reopenAt,getCurrentPosition());
        alternate=next;
        offerAudio=next!=null;
        timing.audioMs=0;
        engine.setTrackSelectionParameters(engine.getTrackSelectionParameters().buildUpon()
                .clearOverridesOfType(C.TRACK_TYPE_AUDIO).setTrackTypeDisabled(C.TRACK_TYPE_AUDIO,false).build());
        prepare(position);
    }
    void restoreAudio() {
        audioSource(null);
        app.toast("Alternate audio unavailable. Original soundtrack restored.");
    }
    int mode() { return timing.mode; }
    void mode(int mode) {
        timing.mode=mode;
        prepare(getCurrentPosition());
    }
    private boolean hasVideo() {
        for(Tracks.Group g:engine.getCurrentTracks().getGroups()) if(g.getType()==C.TRACK_TYPE_VIDEO) return true;
        return false;
    }
    boolean retryBaseLayer() {
        if(timing.mode!=0) return false;
        for(Tracks.Group g:engine.getCurrentTracks().getGroups()) {
            if(g.getType()!=C.TRACK_TYPE_VIDEO) continue;
            for(int i=0;i<g.length;i++) if(VideoPolicy.baseLayer(g.getTrackFormat(i).codecs,false,1)) {
                timing.mode=1;
                prepare(Math.max(0,reopenAt));
                app.toast("Retrying video with the HEVC base layer.");
                return true;
            }
        }
        return false;
    }
    private final Runnable checkVideo=new Runnable() {
        public void run() {
            if(released) return;
            if(!reported && !firstFrame && isPlaying() && missingVideo!=null &&
                    VideoPolicy.missingFrame(reopenAt,getCurrentPosition(),firstFrame,hasVideo())) {
                if(!retryBaseLayer()) {
                    reported=true;
                    pause();
                    missingVideo.run();
                }
            }
            if(!released) postDelayed(this,750);
        }
    };
    void refreshText() {
        removeCallbacks(sidecars);
        if(!released && (external[0]!=null || external[1]!=null)) sidecars.run();
    }
    void resize() {
        int w=getWidth(),h=getHeight();
        if(w<=0 || h<=0) return;
        float target=scale==2?16f/9:scale==3?4f/3:scale==4?2.35f:ratio;
        if((w>h*target)==(scale!=1)) w=Math.round(h*target);
        else h=Math.round(w/target);
        surface.setLayoutParams(new LayoutParams(w,h,Gravity.CENTER));
    }
    @Override protected void onSizeChanged(int w,int h,int oldW,int oldH) {
        super.onSizeChanged(w,h,oldW,oldH);
        resize();
        applyStyle();
    }
    int audioDelay() { return timing.audioMs; }
    void audioDelay(int ms) { timing.audioMs=ms;refreshText(); }
    void applyStyle() {
        timing.subtitleMs=delay[0];
        refreshText();
        for(int i=0;i<2;i++) {
            TextView label=text[i];
            label.setTextSize(Integer.parseInt(SIZES[size[i]]));
            label.setShadowLayer(5f,1,2,Color.BLACK);
            label.setTextColor(style==2?Color.YELLOW:Color.WHITE);
            label.setBackgroundColor(style==1?0xb3000000:style==3?0xff000000:0);
            LayoutParams p=(LayoutParams)label.getLayoutParams();
            p.topMargin=p.bottomMargin=getHeight()*offset[i]/100;
            if(adjusting) p.bottomMargin=Math.max(p.bottomMargin,app.dp(84));
            p.leftMargin=p.rightMargin=app.dp(32);
            label.setLayoutParams(p);
        }
    }
    private void caption(int i,String lines) {
        if(lines.contentEquals(text[i].getText())) return;
        text[i].setText(lines);
        text[i].setVisibility(lines.isEmpty()?GONE:VISIBLE);
    }
    void clear(int i) {
        generation[i]++;
        selected[i]=null;
        external[i]=null;
        caption(i,"");
        if(i==0) bitmap.setImageDrawable(null);
    }
    private final Runnable sidecars=new Runnable() {
        public void run() {
            if(released) return;
            boolean active=external[0]!=null || external[1]!=null;
            if(active) {
                int ms=getCurrentPosition()+timing.audioMs;
                for(int i=0;i<2;i++) if(external[i]!=null) caption(i,external[i].at(ms-delay[i]));
            }
            if(active) postDelayed(this,isPlaying()?32:160);
        }
    };
    int getDuration() { return (int)Math.max(0,Math.min(Integer.MAX_VALUE,engine.getDuration())); }
    int getCurrentPosition() { return (int)Math.max(0,Math.min(Integer.MAX_VALUE,engine.getCurrentPosition())); }
    boolean isPlaying() { return engine.isPlaying(); }
    void seekTo(int ms) { seek(ms,false); }
    void seek(int ms,boolean exact) {
        if(released || !engine.isCurrentMediaItemSeekable()) return;
        engine.setSeekParameters(exact?SeekParameters.EXACT:SeekParameters.CLOSEST_SYNC);
        engine.seekTo(Math.max(0,ms));
    }
    void start() { if(!released) engine.play(); }
    void pause() { if(!released) engine.pause(); }
    void stopPlayback() {
        if(released) return;
        released=true;
        removeCallbacks(checkVideo);
        removeCallbacks(sidecars);
        engine.clearVideoSurfaceView(surface);
        engine.release();
    }
}
