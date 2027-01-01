package net.lycro.stremio.tv;

import android.app.AlertDialog;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaPlayer;
import android.os.Build;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.*;

/** Remote-first transport. Closed controls leave the video and subtitle surface unobstructed. */
final class TVControls extends FrameLayout {
    private final MainActivity app;
    private final SharedPreferences prefs;
    private final VideoView video;
    private final TextView elapsed, remaining, pause, speed, zoom, audio, timer;
    private final ProgressBar bar;
    private final boolean trailer;
    private final Runnable tracks;
    private MediaPlayer media;
    private long sleepAt, hideAt;
    private boolean muted, cropped;
    private int rate;
    static final String[] RATES={"0.5","0.75","1","1.25","1.5","1.75","2"};
    static final String[] STEPS={"5","10","15","30","60"};
    static final String[] DELAYS={"3","5","8","12"};
    private static final int MATCH=-1, WRAP=-2;
    private int dp(int n) { return app.dp(n); }
    private TextView button(LinearLayout row,String name,Runnable fn) {
        TextView control=app.action(name,fn);
        control.setTextSize(14);
        control.setPadding(dp(11),dp(7),dp(11),dp(7));
        app.append(row,control);
        return control;
    }
    TVControls(MainActivity app,SharedPreferences prefs,VideoView video,String title,boolean trailer,Runnable tracks,Runnable next) {
        super(app);
        this.app=app;
        this.video=video;
        this.prefs=prefs;
        this.trailer=trailer;
        this.tracks=tracks;
        muted=prefs.getBoolean(trailer?"muted":"playerMuted",false);
        cropped=!trailer && prefs.getBoolean("crop",false);
        rate=trailer?2:prefs.getInt("rate",2);
        setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{0xd0000000,0x10000000,0x08000000,0x66000000,0xff000000}));
        LinearLayout top=app.stack(true);
        top.setPadding(dp(32),dp(16),dp(32),0);
        button(top,"‹  Back",app::onBackPressed);
        TextView name=app.label(title,19,Color.WHITE,true);
        name.setSingleLine(true);
        name.setEllipsize(android.text.TextUtils.TruncateAt.END);
        top.addView(name,new LinearLayout.LayoutParams(0,WRAP,1));
        TextClock clock=new TextClock(app);
        clock.setTextColor(Color.WHITE);
        clock.setTextSize(16);
        top.addView(clock);
        addView(top,new LayoutParams(MATCH,WRAP,Gravity.TOP));
        LinearLayout bottom=app.stack(false);
        bottom.setPadding(dp(30),0,dp(30),dp(20));
        LinearLayout line=app.stack(true);
        elapsed=app.label("0:00",14,Color.WHITE,true);
        remaining=app.label("",14,Color.WHITE,true);
        line.addView(elapsed);
        bar=new ProgressBar(app,null,android.R.attr.progressBarStyleHorizontal);
        bar.setMax(10000);
        bar.setProgressTintList(android.content.res.ColorStateList.valueOf(0xffef1534));
        bar.setProgressBackgroundTintList(android.content.res.ColorStateList.valueOf(0x88ffffff));
        LinearLayout.LayoutParams slider=new LinearLayout.LayoutParams(0,dp(14),1);
        slider.setMargins(dp(14),0,dp(14),0);
        line.addView(bar,slider);
        line.addView(remaining);
        app.append(bottom,line);
        LinearLayout actions=app.stack(true);
        HorizontalScrollView rail=new HorizontalScrollView(app);
        rail.setFocusable(false);
        rail.setHorizontalScrollBarEnabled(false);
        rail.addView(actions);
        int step=step();
        button(actions,"−"+step+"s",() -> seek(-step));
        pause=button(actions,"Pause",this::toggle);
        button(actions,"+"+step+"s",() -> seek(step));
        if(next!=null) button(actions,"Next episode",next);
        audio=button(actions,muted?"Unmute":"Mute",this::sound);
        if(!trailer) button(actions,"Audio & subtitles",tracks);
        speed=button(actions,RATES[rate]+"×",this::speeds);
        speed.setVisibility(Build.VERSION.SDK_INT<23?GONE:VISIBLE);
        zoom=button(actions,cropped?"Fit":"Fill",() -> {
            cropped=!cropped;
            if(remember()) prefs.edit().putBoolean("crop",cropped).apply();
            resize();
        });
        timer=button(actions,"Sleep timer",this::sleep);
        button(actions,"Info",this::information);
        bottom.addView(rail);
        addView(bottom,new LayoutParams(MATCH,WRAP,Gravity.BOTTOM));
        setVisibility(INVISIBLE);
        video.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob) -> resize());
    }
    private boolean remember() { return !trailer && prefs.getBoolean("remember",true); }
    private int step() { return Integer.parseInt(STEPS[prefs.getInt("step",1)]); }
    void ready(MediaPlayer player) {
        media=player;
        float volume=muted?0f:1f;
        player.setVolume(volume,volume);
        resize();
        if(rate!=2 && Build.VERSION.SDK_INT>=23) applyRate(rate);
        reveal();
        removeCallbacks(tick);
        post(tick);
    }
    private void resize() {
        if (video.getWidth()==0 || video.getHeight()==0 || getHeight()==0) return;
        float scale=cropped?Math.max((float)getWidth()/video.getWidth(),(float)getHeight()/video.getHeight()):1;
        video.setScaleX(scale);
        video.setScaleY(scale);
        zoom.setText(cropped?"Fit":"Fill");
    }
    private void applyRate(int index) {
        if(media==null || Build.VERSION.SDK_INT<23) return;
        try {
            boolean paused=!video.isPlaying();
            media.setPlaybackParams(media.getPlaybackParams().setSpeed(Float.parseFloat(RATES[index])));
            if(paused) video.pause();
            rate=index;
            if(remember()) prefs.edit().putInt("rate",rate).apply();
        } catch(RuntimeException unsupported) {
            rate=2;
            Toast.makeText(app,"This stream does not support changing speed.",Toast.LENGTH_SHORT).show();
        }
        speed.setText(RATES[rate]+"×");
    }
    private void speeds() {
        new AlertDialog.Builder(app).setTitle("Playback speed").setSingleChoiceItems(RATES,rate,(d,i) -> {
            applyRate(i);
            d.dismiss();
            reveal();
        }).show();
    }
    private void sleep() {
        int[] minutes={0,15,30,45,60,90};
        new AlertDialog.Builder(app).setTitle("Pause playback after").setItems(
                new String[]{"Off","15 minutes","30 minutes","45 minutes","1 hour","90 minutes"},(d,i) -> {
            sleepAt=i==0?0:SystemClock.elapsedRealtime()+minutes[i]*60000L;
            timer.setText(i==0?"Sleep timer":"Sleep "+minutes[i]+" min");
            reveal();
        }).show();
    }
    private void information() {
        if(media==null) return;
        String text=media.getVideoWidth()+" × "+media.getVideoHeight()+"    ·    "+RATES[rate]+"×\n"+
                "Buffered "+video.getBufferPercentage()+"%    ·    "+TVPlayback.time(video.getDuration());
        new AlertDialog.Builder(app).setTitle("Playback information").setMessage(text).setPositiveButton("Done",null).show();
    }
    private void toggle() {
        if(video.isPlaying()) video.pause(); else video.start();
        reveal();
    }
    private void sound() {
        muted=!muted;
        if(trailer || remember()) prefs.edit().putBoolean(trailer?"muted":"playerMuted",muted).apply();
        media.setVolume(muted?0:1,muted?0:1);
        audio.setText(muted?"Unmute":"Mute");
        reveal();
    }
    private void reveal() {
        hideAt=SystemClock.elapsedRealtime()+1000L*Integer.parseInt(DELAYS[prefs.getInt("hide",1)]);
        if(getVisibility()!=VISIBLE) {
            setVisibility(VISIBLE);
            pause.requestFocus();
        }
        pause.setText(video.isPlaying()?"Pause":"Play");
    }
    private void seek(int seconds) {
        video.seekTo(TVPlayback.target(video.getCurrentPosition(),video.getDuration(),seconds));
        reveal();
    }
    private static void update(TextView label,String value) {
        if (!value.contentEquals(label.getText())) label.setText(value);
    }
    private final Runnable tick=new Runnable() {
        public void run() {
            if(!isAttachedToWindow() || media==null) return;
            long now=SystemClock.elapsedRealtime();
            if(sleepAt>0 && now>=sleepAt) {
                video.pause();
                sleepAt=0;
                timer.setText("Sleep timer");
                reveal();
            }
            if(getVisibility()==VISIBLE) {
                if(now>=hideAt && video.isPlaying() && hasWindowFocus()) {
                    setVisibility(INVISIBLE);
                    video.requestFocus();
                } else {
                    int pos=video.getCurrentPosition(), total=video.getDuration();
                    bar.setProgress(TVPlayback.progress(pos,total));
                    update(elapsed,TVPlayback.time(pos));
                    update(remaining,total>0?"−"+TVPlayback.time(total-pos):"");
                    update(pause,video.isPlaying()?"Pause":"Play");
                }
            }
            postDelayed(this,350);
        }
    };
    @Override protected void onDetachedFromWindow() {
        removeCallbacks(tick);
        media=null;
        super.onDetachedFromWindow();
    }
    boolean handle(KeyEvent event) {
        if(media==null) return false;
        int code=event.getKeyCode();
        boolean down=event.getAction()==KeyEvent.ACTION_DOWN;
        boolean first=down && event.getRepeatCount()==0;
        switch(code) {
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: if(first) toggle(); return true;
            case KeyEvent.KEYCODE_MEDIA_PLAY: if(first && !video.isPlaying()) toggle(); return true;
            case KeyEvent.KEYCODE_MEDIA_PAUSE: if(first && video.isPlaying()) toggle(); return true;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD: if(down) seek(step()); return true;
            case KeyEvent.KEYCODE_MEDIA_REWIND: if(down) seek(-step()); return true;
            case KeyEvent.KEYCODE_MENU: if(first) { if(trailer) sound(); else tracks.run(); } return true;
            case KeyEvent.KEYCODE_DPAD_LEFT: case KeyEvent.KEYCODE_DPAD_RIGHT:
                if(getVisibility()!=VISIBLE) { if(down) seek(code==KeyEvent.KEYCODE_DPAD_LEFT?-step():step()); return true; }
                break;
            case KeyEvent.KEYCODE_DPAD_CENTER: case KeyEvent.KEYCODE_ENTER:
            case KeyEvent.KEYCODE_DPAD_UP: case KeyEvent.KEYCODE_DPAD_DOWN:
                if(getVisibility()!=VISIBLE) { if(first) reveal(); return true; }
                break;
            default: return false;
        }
        if(down) reveal();
        return false;
    }
}
