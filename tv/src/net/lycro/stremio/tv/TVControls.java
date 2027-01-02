package net.lycro.stremio.tv;

import android.content.*;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.util.*;
import java.text.DateFormat;

/** Desktop transport geometry with explicit remote focus lanes and touch targets. */
final class TVControls extends FrameLayout {
    final MainActivity app;
    final FilmSurface video;
    final SharedPreferences prefs;
    final TrackPanel tracks;
    final boolean trailer;
    final Runnable next;
    final Timeline bar;
    private final TextView elapsed,remaining,clock;
    private final ImageView pause,audio;
    private final Volume volume;
    private final LinearLayout actions,top;
    private final TextView prompt;
    private final PlayerTools tools;
    private final DateFormat time=DateFormat.getTimeInstance(DateFormat.SHORT);
    private long hideAt;
    private int level,rate,lastMinute=-1;
    private int held,consumed;
    private boolean muted,cancelNext;
    private View remembered;
    long sleepAt;
    int sleepEpisodes;
    int markA=-1,markB=-1;
    static final String[] RATES={"0.5","0.75","1","1.25","1.5","1.75","2","0.25","0.9","1.1","1.2"};
    static final String[] STEPS={"5","10","15","30","60"};
    static final String[] DELAYS={"3","5","8","12"};
    private int dp(int n) { return app.dp(n); }
    boolean remember() { return !trailer && prefs.getBoolean("remember",true); }
    private int step() { return Integer.parseInt(STEPS[prefs.getInt("step",1)]); }
    private ImageView icon(LinearLayout row,int id,String title,Runnable action) {
        ImageView image=new ImageView(app);
        image.setImageResource(id);
        image.setContentDescription(title);
        image.setPadding(dp(9),dp(9),dp(9),dp(9));
        image.setFocusable(true);
        image.setColorFilter(Color.WHITE);
        image.setOnFocusChangeListener((v,f) -> {
            GradientDrawable bg=app.panel(f?TVTheme.RED:Color.TRANSPARENT,false);
            bg.setStroke(0,Color.TRANSPARENT);
            bg.setShape(GradientDrawable.OVAL);
            v.setBackground(bg);
            if(f) { if(row==actions) remembered=v;reveal(); }
        });
        image.setOnClickListener(v -> { reveal();action.run(); });
        row.addView(image,dp(40),dp(40));
        return image;
    }
    TVControls(MainActivity owner,SharedPreferences settings,FilmSurface film,String title,boolean preview,Runnable advance) {
        super(owner);
        app=owner;video=film;prefs=settings;trailer=preview;next=advance;
        tracks=new TrackPanel(app,video,prefs);
        tools=new PlayerTools(this);
        rate=trailer?2:prefs.getInt("rate",2);
        level=prefs.getInt(trailer?"previewLevel":"volume",100);
        muted=prefs.getBoolean(trailer?"muted":"playerMuted",false);
        setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{0xe0000000,0x11000000,0x00000000,0x11000000,0xe8000000}));
        top=app.stack(true);
        top.setPadding(dp(12),dp(5),dp(12),0);
        icon(top,R.drawable.ic_chevron_back,"Back",app::onBackPressed);
        TextView name=app.label(title,16,Color.WHITE,true);
        name.setSingleLine();
        name.setEllipsize(android.text.TextUtils.TruncateAt.END);
        top.addView(name,new LinearLayout.LayoutParams(0,-2,1));
        clock=app.label("",13,Color.WHITE,true);
        top.addView(clock);
        addView(top,new LayoutParams(-1,-2,Gravity.TOP));
        LinearLayout bottom=app.stack(false);
        bottom.setPadding(dp(18),0,dp(18),dp(7));
        LinearLayout line=app.stack(true);
        elapsed=app.label("0:00",13,Color.WHITE,true);
        remaining=app.label("",13,Color.WHITE,true);
        elapsed.setPadding(0,dp(24),0,0);
        remaining.setPadding(0,dp(24),0,0);
        line.addView(elapsed);
        ScrubPreview frame=new ScrubPreview(app,video,prefs.getBoolean("seekImages",false));
        addView(frame,dp(152),dp(86));
        bar=new Timeline(app,video,this::reveal,frame);
        LinearLayout.LayoutParams slider=new LinearLayout.LayoutParams(0,dp(53),1);
        slider.setMargins(dp(12),0,dp(12),0);
        line.addView(bar,slider);
        line.addView(remaining);
        bottom.addView(line);
        actions=app.stack(true);
        HorizontalScrollView rail=new HorizontalScrollView(app);
        rail.setFocusable(false);
        rail.setFillViewport(true);
        rail.setHorizontalScrollBarEnabled(false);
        rail.addView(actions);
        icon(actions,R.drawable.ic_skip_back,"Back "+step()+" seconds",() -> jump(-step()));
        pause=icon(actions,R.drawable.ic_pause,"Pause",this::toggle);
        icon(actions,R.drawable.ic_skip_forward,"Forward "+step()+" seconds",() -> jump(step()));
        if(next!=null) icon(actions,R.drawable.ic_next,"Next episode",next);
        audio=icon(actions,R.drawable.ic_volume_high,"Mute",this::sound);
        volume=new Volume();
        actions.addView(volume,dp(90),dp(40));
        actions.addView(new View(app),new LinearLayout.LayoutParams(0,1,1));
        icon(actions,R.drawable.ic_cast,"Cast",tools::cast);
        icon(actions,R.drawable.ic_star,"Title information",tools::title);
        icon(actions,R.drawable.ic_speed,"Playback speed",this::speed);
        icon(actions,R.drawable.ic_subtitles,"Subtitles",() -> tracks.tracks(false));
        icon(actions,R.drawable.ic_audio_tracks,"Audio tracks",() -> tracks.tracks(true));
        icon(actions,R.drawable.ic_settings_upscaler,"Picture and quality",tools::picture);
        if(next!=null || app.hasEpisodes()) icon(actions,R.drawable.ic_episodes,"Episodes",app::episodeMenu);
        icon(actions,R.drawable.ic_aspect,"Aspect ratio",this::scale);
        icon(actions,R.drawable.ic_more_horizontal,"More · Sleep timer",tools::more);
        bottom.addView(rail);
        addView(bottom,new LayoutParams(-1,-2,Gravity.BOTTOM));
        prompt=app.action("Cancel next episode",() -> { cancelNext=true;promptHide(); });
        LayoutParams p=new LayoutParams(-2,-2,Gravity.END|Gravity.BOTTOM);
        p.setMargins(0,0,dp(22),dp(112));
        prompt.setVisibility(GONE);
        addView(prompt,p);
        setVisibility(INVISIBLE);
        setOnClickListener(v -> hide());
        video.setOnClickListener(v -> reveal());
        applyAudio();
        video.engine.setPlaybackSpeed(Float.parseFloat(RATES[rate]));
    }
    private void promptHide() { prompt.setVisibility(GONE);pause.requestFocus(); }
    void ready() {
        reveal();
        removeCallbacks(tick);
        post(tick);
    }
    private void applyAudio() {
        video.engine.setVolume(muted?0:level/100f);
        audio.setImageResource(muted?R.drawable.ic_volume_off:R.drawable.ic_volume_high);
        audio.setContentDescription(muted?"Unmute":"Mute");
        volume.setContentDescription("Volume "+(muted?0:level)+"%");
        volume.invalidate();
        if(trailer || remember()) prefs.edit().putBoolean(trailer?"muted":"playerMuted",muted)
                .putInt(trailer?"previewLevel":"volume",level).apply();
    }
    private void sound() { muted=!muted;if(level==0) level=60;applyAudio(); }
    private final class Volume extends View {
        final Paint brush=new Paint(Paint.ANTI_ALIAS_FLAG);
        boolean editing;
        Volume() {
            super(app);
            setFocusable(true);
            setOnClickListener(v -> edit(!editing));
            setOnFocusChangeListener((v,f) -> {
                if(f) { remembered=v;reveal(); }
                else edit(false);
                invalidate();
            });
        }
        void edit(boolean active) {
            editing=active;
            invalidate();
        }
        @Override protected void onDraw(Canvas canvas) {
            float edge=dp(8),y=getHeight()/2f,end=getWidth()-edge;
            if(isFocused()) {
                y+=dp(7);
                brush.setColor(Color.WHITE);
                brush.setTextAlign(Paint.Align.CENTER);
                brush.setTextSize(dp(12));
                String percent=(muted?0:level)+"%";
                canvas.drawText(editing?"‹   "+percent+"   ›":"OK   "+percent,getWidth()/2f,dp(14),brush);
            }
            float x=edge+(end-edge)*(muted?0:level)/100;
            brush.setStrokeWidth(dp(3));brush.setColor(0x66ffffff);
            canvas.drawLine(edge,y,end,y,brush);
            brush.setColor(isFocused()?TVTheme.RED:Color.WHITE);
            canvas.drawLine(edge,y,x,y,brush);
            canvas.drawCircle(x,y,dp(isFocused()?7:5),brush);
        }
        void adjust(int amount) {
            level=Math.max(0,Math.min(100,amount));muted=level==0;applyAudio();
        }
        @Override public boolean onTouchEvent(MotionEvent e) {
            if(e.getActionMasked()==MotionEvent.ACTION_DOWN) getParent().requestDisallowInterceptTouchEvent(true);
            reveal();
            adjust(Math.round((e.getX()-dp(8))*100/Math.max(1,getWidth()-dp(16))));
            return true;
        }
    }
    private void speed() {
        String[] values={"0.25","0.5","0.75","0.9","1","1.1","1.2","1.25","1.5","1.75","2"};
        new Sheet.Builder(app).setTitle("Playback speed").setSingleChoiceItems(values,Arrays.asList(values).indexOf(RATES[rate]),(d,i) -> {
            rate=Arrays.asList(RATES).indexOf(values[i]);
            video.engine.setPlaybackSpeed(Float.parseFloat(values[i]));
            lastMinute=-1;
            if(remember()) prefs.edit().putInt("rate",rate).apply();
        }).show();
    }
    private void scale() {
        new Sheet.Builder(app).setTitle("Aspect ratio").setSingleChoiceItems(FilmSurface.SCALES,video.scale,(d,i) -> {
            video.scale=i;
            video.resize();
            if(remember()) prefs.edit().putInt("aspect",i).apply();
        }).show();
    }
    private void toggle() {
        if(video.engine.getPlayWhenReady()) video.pause();else video.start();
        reveal();
    }
    void reveal() {
        if(video.released || !app.sheets.isEmpty()) return;
        hideAt=SystemClock.elapsedRealtime()+1000L*Integer.parseInt(DELAYS[prefs.getInt("hide",1)]);
        if(getVisibility()!=VISIBLE) {
            setVisibility(VISIBLE);
            if(remembered==null || !remembered.isShown() || !remembered.requestFocus()) pause.requestFocus();
        }
        boolean play=video.engine.getPlayWhenReady();
        String label=play?"Pause":"Play";
        if(!label.contentEquals(pause.getContentDescription())) {
            pause.setContentDescription(label);
            pause.setImageResource(play?R.drawable.ic_pause:R.drawable.ic_play);
        }
    }
    void hide() {
        held=0;bar.cancel();setVisibility(INVISIBLE);
        if(app.sheets.isEmpty()) video.requestFocus();
    }
    private void jump(int seconds) {
        video.seekTo(TVPlayback.target(video.getCurrentPosition(),video.getDuration(),seconds));reveal();
    }
    private static void update(TextView label,String value) {
        if(!value.contentEquals(label.getText())) label.setText(value);
    }
    boolean shouldAdvance() { return !cancelNext && sleepEpisodes!=1 && prefs.getBoolean("autonext",true); }
    private final Runnable tick=new Runnable() {
        public void run() {
            if(!isAttachedToWindow() || video.released) return;
            long now=SystemClock.elapsedRealtime();
            if(sleepAt>0 && now>=sleepAt) { video.pause();sleepAt=0;reveal(); }
            int pos=video.getCurrentPosition(),total=video.getDuration();
            if(markB>markA && markA>=0 && pos>=markB && video.isPlaying() && !bar.scrub.active()) video.seek(markA,true);
            int seconds=(total-pos+999)/1000;
            boolean imminent=next!=null && shouldAdvance() && seconds>0 && seconds<=15;
            if(imminent) {
                if(prompt.getVisibility()!=VISIBLE) { reveal();prompt.setVisibility(VISIBLE); }
                update(prompt,"Next episode in "+seconds+"s    ·    Cancel");
            } else if(prompt.getVisibility()==VISIBLE) promptHide();
            if(getVisibility()==VISIBLE) {
                if(now>=hideAt && !imminent && held==0 && !bar.scrub.active() && video.isPlaying() && app.sheets.isEmpty()) hide();
                else {
                    bar.refresh();
                    update(elapsed,TVPlayback.time(pos));
                    update(remaining,total>0?"−"+TVPlayback.time(total-pos)+"   /   "+TVPlayback.time(total):"Live");
                    int minute=(int)(System.currentTimeMillis()/60000L);
                    int end=(int)((total-pos)/video.engine.getPlaybackParameters().speed/60000);
                    if(lastMinute!=minute || end!=lastEnd) {
                        long wall=System.currentTimeMillis();
                        update(clock,time.format(new Date(wall))+(total>0?"   ·   Ends at "+time.format(new Date(wall+Math.round((total-pos)/video.engine.getPlaybackParameters().speed))):""));
                        lastMinute=minute;lastEnd=end;
                    }
                }
            }
            postDelayed(this,markB>0?80:getVisibility()==VISIBLE?300:750);
        }
    };
    private int lastEnd;
    @Override protected void onDetachedFromWindow() { removeCallbacks(tick);super.onDetachedFromWindow(); }
    boolean handle(KeyEvent e) {
        int code=e.getKeyCode();
        boolean down=e.getAction()==KeyEvent.ACTION_DOWN,first=down && e.getRepeatCount()==0;
        if(!down && code==consumed) { consumed=0;return true; }
        if(code==held && !down && held!=0) {
            held=0;
            if(!e.isCanceled()) bar.commit();else bar.cancel();
            reveal();return true;
        }
        if(!down) return false;
        if(held!=0 && (code==KeyEvent.KEYCODE_DPAD_UP || code==KeyEvent.KEYCODE_DPAD_DOWN)) {
            // A quick direction change can arrive before the horizontal key-up.
            held=0;
            bar.cancel();
        }
        if(held!=0 && code!=held && code!=KeyEvent.KEYCODE_BACK && code!=KeyEvent.KEYCODE_ENTER
                && code!=KeyEvent.KEYCODE_DPAD_CENTER) return true;
        boolean visible=getVisibility()==VISIBLE;
        switch(code) {
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: if(first) toggle();return true;
            case KeyEvent.KEYCODE_MEDIA_PLAY: if(first) { video.start();reveal(); }return true;
            case KeyEvent.KEYCODE_MEDIA_PAUSE: if(first) { video.pause();reveal(); }return true;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD: if(first) jump(step());return true;
            case KeyEvent.KEYCODE_MEDIA_REWIND: if(first) jump(-step());return true;
            case KeyEvent.KEYCODE_MENU: if(first) { reveal();tools.more(); }return true;
            case KeyEvent.KEYCODE_BACK:
                if(volume.editing) { volume.edit(false);consumed=code;return true; }
                if(bar.scrub.active()) { held=0;bar.cancel();consumed=code;return true; }return false;
            case KeyEvent.KEYCODE_DPAD_LEFT: case KeyEvent.KEYCODE_DPAD_RIGHT:
                int sign=code==KeyEvent.KEYCODE_DPAD_LEFT?-1:1;
                if(!visible || video.isFocused() || consumed==code) {
                    if(first) { consumed=code;jump(sign*step()); }
                    return true;
                }
                reveal();
                if(bar.isFocused()) { held=code;bar.move(sign,e.getEventTime());return true; }
                if(volume.isFocused() && volume.editing) { volume.adjust((muted?0:level)+sign*5);return true; }
                return false;
            case KeyEvent.KEYCODE_DPAD_DOWN: case KeyEvent.KEYCODE_DPAD_UP:
                reveal();
                boolean up=code==KeyEvent.KEYCODE_DPAD_UP;
                if(!visible && !up) return true;
                if(bar.isFocused()) {
                    if(!up) {
                        if(remembered==null || !remembered.isShown() || !remembered.requestFocus()) pause.requestFocus();
                    } else if(prompt.isShown()) prompt.requestFocus();
                    else top.getChildAt(0).requestFocus();
                } else if(prompt.isFocused()) {
                    if(up) top.getChildAt(0).requestFocus();else bar.requestFocus();
                } else if(top.hasFocus()) {
                    if(!up) { if(prompt.isShown()) prompt.requestFocus();else bar.requestFocus(); }
                } else if(up) bar.requestFocus();
                else if(volume.editing) volume.edit(false);
                else hide();
                return true;
            case KeyEvent.KEYCODE_DPAD_CENTER: case KeyEvent.KEYCODE_ENTER:
                reveal();
                if(!visible || bar.scrub.active()) {
                    held=0;bar.commit();consumed=code;return true;
                }
                if(volume.isFocused()) {
                    if(first) volume.performClick();consumed=code;return true;
                }
                return false;
            default:return false;
        }
    }
}
