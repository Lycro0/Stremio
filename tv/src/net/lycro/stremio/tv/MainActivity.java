package net.lycro.stremio.tv;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.text.InputType;
import android.text.TextUtils;
import android.util.LruCache;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.*;
import java.util.concurrent.*;
import static net.lycro.stremio.tv.Catalog.*;

public final class MainActivity extends Activity {
    private static final int WHITE = Color.WHITE, GRAY = 0xffcbccd3, BG = 0xff09090c, RED = 0xffff2b42;
    private static final int MATCH = -1, WRAP = -2;
    private final Handler ui = new Handler(android.os.Looper.getMainLooper());
    private final ExecutorService io = Executors.newFixedThreadPool(4);
    private final ThreadPoolExecutor art = (ThreadPoolExecutor) Executors.newFixedThreadPool(3);
    private final LruCache<String,Bitmap> cache = new LruCache<String,Bitmap>(12*1024*1024) {
        protected int sizeOf(String id, Bitmap image) { return image.getByteCount(); }
    };
    private final ArrayDeque<View> history = new ArrayDeque<>();
    private FrameLayout root;
    private SharedPreferences prefs;
    private VideoView playing;
    private String positionKey;
    private boolean resumed;
    private View home;
    private Runnable rotate;
    private final Random mix = new Random();

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        prefs = getSharedPreferences("tv", MODE_PRIVATE);
        root = new FrameLayout(this);
        root.setBackgroundColor(BG);
        setContentView(root);
        showHome();
    }

    private int dp(int size) { return Math.round(size * getResources().getDisplayMetrics().density); }
    private LinearLayout stack(boolean across) {
        LinearLayout view = new LinearLayout(this);
        view.setOrientation(across ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        if (across) view.setGravity(Gravity.CENTER_VERTICAL);
        return view;
    }
    private TextView label(String value, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        if (bold) view.setTypeface(Typeface.DEFAULT_BOLD);
        view.setLineSpacing(0,1.1f);
        return view;
    }
    private GradientDrawable panel(int color, boolean focused) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(dp(6));
        if (focused) bg.setStroke(dp(3), WHITE);
        return bg;
    }
    private TextView action(String name, Runnable fn) {
        TextView button = label(name, 15, WHITE, true);
        button.setGravity(Gravity.CENTER);
        button.setPadding(dp(14),dp(10),dp(14),dp(10));
        button.setMinHeight(dp(44));
        button.setFocusable(true);
        button.setClickable(true);
        button.setBackground(panel(0xff25252e,false));
        button.setOnFocusChangeListener((v,f) -> {
            v.setBackground(panel(f ? WHITE : 0xff25252e,false));
            button.setTextColor(f ? BG : WHITE);
        });
        button.setOnClickListener(v -> fn.run());
        return button;
    }
    private void append(LinearLayout parent, View child) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(parent.getOrientation() == LinearLayout.VERTICAL ? MATCH : WRAP, WRAP);
        p.setMargins(0,dp(4),dp(8),dp(4));
        parent.addView(child,p);
    }
    private HorizontalScrollView horizontal(LinearLayout row) {
        HorizontalScrollView scroll = new HorizontalScrollView(this);
        scroll.setHorizontalScrollBarEnabled(false);
        scroll.setFocusable(false);
        scroll.addView(row);
        return scroll;
    }
    private View screen() { return root.getChildAt(0); }
    private void show(View next, boolean push) {
        if (push && screen() != null) {
            View focused = root.findFocus();
            if (focused != null && focused.getId() == View.NO_ID) focused.setId(View.generateViewId());
            screen().setTag(focused == null ? 0 : focused.getId());
            history.push(screen());
        }
        root.removeAllViews();
        root.addView(next, MATCH, MATCH);
        if (next.getTag() instanceof Integer) {
            int lastFocus = (Integer)next.getTag();
            View previous = next.findViewById(lastFocus);
            if (previous != null) previous.requestFocus();
        }
    }
    private LinearLayout page(String title) {
        ScrollView scroll = new ScrollView(this);
        LinearLayout body = stack(false);
        body.setPadding(dp(40),dp(24),dp(40),dp(42));
        scroll.addView(body);
        LinearLayout nav = stack(true);
        append(nav,action("‹  Back",this::onBackPressed));
        append(nav,label(title,24,WHITE,true));
        append(body,nav);
        show(scroll,true);
        nav.getChildAt(0).requestFocus();
        return body;
    }
    private void artwork(ImageView target, String url, int width) {
        String key = width + ":" + url;
        target.setTag(key);
        Bitmap available = cache.get(key);
        target.setImageBitmap(available);
        if (available != null || !https(url)) return;
        Runnable load = () -> {
            try {
                Bitmap result = image(url,width);
                if (result == null) return;
                cache.put(key,result);
                ui.post(() -> { if (key.equals(target.getTag())) target.setImageBitmap(result); });
            } catch (Exception ignored) { /* The text title stays visible. */ }
        };
        if (width > 500) io.execute(load); else art.execute(load);
    }
    private interface Result { void done(JSONObject data) throws Exception; }
    private void fetch(LinearLayout host, String url, Result callback) {
        TextView loading = label("Loading…",15,GRAY,false);
        append(host,loading);
        io.execute(() -> {
            try {
                JSONObject response = json(url);
                ui.post(() -> {
                    if (isDestroyed()) return;
                    host.removeView(loading);
                    try { callback.done(response); }
                    catch (Exception e) { append(host,label("Source returned incomplete data.",15,GRAY,false)); }
                });
            } catch (Exception e) {
                ui.post(() -> {
                    if (isDestroyed()) return;
                    host.removeView(loading);
                    TextView retry = action("Couldn’t load this source. Retry",() -> {});
                    retry.setOnClickListener(v -> {
                        host.removeView(v);
                        fetch(host,url,callback);
                    });
                    append(host,retry);
                });
            }
        });
    }
    private LinearLayout facts(JSONObject title) {
        LinearLayout row = stack(true);
        String score = text(title,"imdbRating");
        if (score.matches("[0-9]{1,2}(\\.[0-9])?")) {
            ImageView imdb = new ImageView(this);
            imdb.setImageResource(R.drawable.imdb);
            imdb.setContentDescription("IMDb");
            row.addView(imdb,dp(36),dp(18));
            append(row,label("  " + score,14,0xffffd64c,true));
        }
        for (String value : new String[]{date(title),text(title,"runtime"), titles(title,"genres")}) {
            if (!value.isEmpty()) append(row,label("  " + value,14,GRAY,false));
        }
        return row;
    }
    private void showHome() {
        history.clear();
        if (rotate != null) ui.removeCallbacks(rotate);
        art.getQueue().clear();
        ScrollView scroll = new ScrollView(this);
        home = scroll;
        LinearLayout body = stack(false);
        scroll.addView(body);
        body.setPadding(dp(36),dp(16),dp(28),dp(36));
        LinearLayout nav = stack(true);
        append(nav,label("STREMIO    ",21,RED,true));
        append(nav,action("Home",this::showHome));
        append(nav,action("Search",() -> entry(false)));
        append(nav,action("My List",this::library));
        append(nav,action("Sources",() -> entry(true)));
        append(body,horizontal(nav));
        FrameLayout hero = new FrameLayout(this);
        int height = Math.max(210, Math.min(320, getResources().getConfiguration().screenHeightDp / 2));
        body.addView(hero,MATCH,dp(height));
        ImageView scene = new ImageView(this);
        scene.setScaleType(ImageView.ScaleType.CENTER_CROP);
        hero.addView(scene,MATCH,MATCH);
        View shade = new View(this);
        shade.setBackground(new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,new int[]{BG,0xdc09090c,0x2209090c}));
        hero.addView(shade,MATCH,MATCH);
        LinearLayout info = stack(false);
        info.setGravity(Gravity.CENTER_VERTICAL);
        info.setPadding(dp(12),0,dp(10),0);
        hero.addView(info,(int)(getResources().getDisplayMetrics().widthPixels*.58),MATCH);
        TextView header = label("Discover films and series",27,WHITE,true);
        header.setMaxLines(2);
        TextView copy = label("Browse popular titles or search by name.",14,GRAY,false);
        copy.setMaxLines(height < 250 ? 2 : 3);
        copy.setEllipsize(TextUtils.TruncateAt.END);
        append(info,header);
        FrameLayout tags = new FrameLayout(this);
        info.addView(tags,MATCH,dp(36));
        append(info,copy);
        LinearLayout controls = stack(true);
        List<JSONObject> pool = new ArrayList<>();
        int[] index = {0};
        Runnable display = () -> {
            if (pool.isEmpty()) return;
            JSONObject t = pool.get(index[0]);
            header.setText(t.optString("name"));
            copy.setText(text(t,"description"));
            tags.removeAllViews();
            tags.addView(facts(t));
            artwork(scene,text(t,"background"),1080);
        };
        rotate = new Runnable() {
            public void run() {
                if (pool.size() > 1 && resumed && screen() == home) {
                    index[0] = (index[0]+1)%pool.size();
                    display.run();
                }
                ui.postDelayed(this,22000);
            }
        };
        append(controls,action("Details",() -> { if (!pool.isEmpty()) details(pool.get(index[0])); }));
        for (int step : new int[]{-1,1}) {
            append(controls,action(step < 0 ? "‹  Prev" : "Next  ›",() -> {
                if (pool.isEmpty()) return;
                index[0] = (index[0]+pool.size()+step)%pool.size();
                display.run();
                ui.removeCallbacks(rotate);
                ui.postDelayed(rotate,22000);
            }));
        }
        append(info,controls);
        // Some launchers leave the window in touch mode. The first remote
        // direction should move the highlight instead of just acquiring one.
        View homeButton = nav.getChildAt(1);
        View detailsButton = controls.getChildAt(0);
        homeButton.setId(View.generateViewId());
        detailsButton.setId(View.generateViewId());
        homeButton.setNextFocusDownId(detailsButton.getId());
        detailsButton.setNextFocusUpId(homeButton.getId());
        homeButton.setFocusableInTouchMode(true);
        show(scroll,false);
        homeButton.requestFocus();
        for (String type : new String[]{"movie","series"}) {
            append(body,label("movie".equals(type) ? "Popular films" : "Popular series",18,WHITE,true));
            LinearLayout host = stack(false);
            body.addView(host,MATCH,WRAP);
            fetch(host,BASE+"/catalog/"+type+"/top.json", response -> {
                if (home != scroll) return;
                JSONArray list = response.getJSONArray("metas");
                posters(host,list);
                boolean empty = pool.isEmpty();
                JSONObject selected = empty ? null : pool.get(index[0]);
                for (int n=0;n<list.length();n++) {
                    JSONObject item = list.optJSONObject(n);
                    if (item == null || !https(text(item,"background"))) continue;
                    int slot = mix.nextInt(pool.size()+1);
                    pool.add(slot,item);
                }
                if (selected != null) index[0] = pool.indexOf(selected);
                if (empty && !pool.isEmpty()) {
                    display.run();
                    ui.postDelayed(rotate,22000);
                }
            });
        }
    }
    private void posters(LinearLayout body, JSONArray list) {
        if (list.length() == 0) { append(body,label("No titles found.",15,GRAY,false)); return; }
        LinearLayout row = stack(true);
        HorizontalScrollView rail = horizontal(row);
        body.addView(rail);
        // Keep at most the visible posters and two neighbours on either side
        // referenced by a row on low-memory sticks.
        List<String> urls = new ArrayList<>();
        for (int i=0;i<Math.min(50,list.length());i++) {
            JSONObject title = list.optJSONObject(i);
            if (title == null) continue;
            LinearLayout card = stack(false);
            card.setPadding(dp(5),dp(5),dp(5),dp(5));
            card.setFocusable(true);
            card.setOnFocusChangeListener((v,f) -> v.setBackground(panel(f ? 0xff302832 : BG,f)));
            card.setOnClickListener(v -> details(title));
            ImageView poster = new ImageView(this);
            poster.setScaleType(ImageView.ScaleType.CENTER_CROP);
            poster.setBackgroundColor(0xff1d1d21);
            card.addView(poster,dp(105),dp(157));
            urls.add(text(title,"poster"));
            TextView name = label(" "+title.optString("name"),12,WHITE,true);
            name.setSingleLine();
            name.setEllipsize(TextUtils.TruncateAt.END);
            card.addView(name,dp(105),dp(26));
            row.addView(card);
        }
        Runnable visible = () -> {
            if (isDestroyed() || !rail.isShown()) return;
            int left = rail.getScrollX() - dp(230), right = rail.getScrollX() + rail.getWidth() + dp(230);
            for (int i=0;i<row.getChildCount();i++) {
                LinearLayout card = (LinearLayout)row.getChildAt(i);
                ImageView image = (ImageView)card.getChildAt(0);
                if (card.getRight()<left || card.getLeft()>right) {
                    image.setTag(null);
                    image.setImageDrawable(null);
                } else if (image.getTag()==null) artwork(image,urls.get(i),235);
            }
        };
        rail.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob) -> visible.run());
        rail.getViewTreeObserver().addOnScrollChangedListener(visible::run);
    }
    private void entry(boolean source) {
        LinearLayout body = page(source ? "Streaming source" : "Search");
        EditText box = new EditText(this);
        box.setSingleLine();
        box.setTextSize(18);
        box.setInputType(InputType.TYPE_CLASS_TEXT | (source ? InputType.TYPE_TEXT_VARIATION_URI : InputType.TYPE_TEXT_FLAG_CAP_WORDS));
        box.setHint(source ? "https://…/manifest.json" : "Film or series title");
        if (source) {
            append(body,label("Use a trusted Stremio add-on with direct HTTPS streams. It receives the ID when you request sources. Saved only on this TV.",15,GRAY,false));
            append(body,label("Current source   ·   "+prefs.getString("provider","None configured"),16,WHITE,true));
        }
        append(body,box);
        LinearLayout results = stack(false);
        Runnable submit = () -> {
            String value = box.getText().toString().trim();
            if (value.isEmpty()) { box.requestFocus(); return; }
            ((InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(box.getWindowToken(),0);
            results.removeAllViews();
            LinearLayout session = stack(false);
            results.addView(session);
            if (source) {
                if (!https(value) || !value.endsWith("/manifest.json")) {
                    append(session,label("Enter an HTTPS manifest address ending in /manifest.json.",16,WHITE,false));
                    return;
                }
                fetch(session,value, data -> {
                    if (!session.isShown()) return;
                    if (!data.getJSONArray("resources").toString().contains("\"stream\"")) {
                        append(session,label("This add-on doesn’t provide streams.",15,GRAY,false)); return;
                    }
                    String name = data.getString("name");
                    prefs.edit().putString("provider",name).putString("manifest",value).apply();
                    toast("Added "+name);
                    onBackPressed();
                });
            } else {
                for (String type : new String[]{"movie","series"}) {
                    append(session,label(type.equals("movie") ? "Films" : "Series",18,WHITE,true));
                    LinearLayout host = stack(false);
                    session.addView(host);
                    fetch(host,BASE+"/catalog/"+type+"/top/search="+Uri.encode(value)+".json",
                          result -> posters(host,result.getJSONArray("metas")));
                }
            }
        };
        box.setImeOptions(EditorInfo.IME_ACTION_DONE);
        box.setOnEditorActionListener((v,id,event) -> { submit.run(); return true; });
        append(body,action(source ? "Save source" : "Find titles",submit));
        if (source && prefs.contains("manifest")) append(body,action("Remove source",() -> {
            prefs.edit().remove("manifest").remove("provider").apply();
            onBackPressed();
        }));
        body.addView(results);
        box.requestFocus();
    }

    private void library() {
        LinearLayout body = page("My List");
        JSONArray list = new JSONArray();
        for (Map.Entry<String,?> item : prefs.getAll().entrySet()) {
            if (!item.getKey().startsWith("saved/")) continue;
            try { list.put(new JSONObject(item.getValue().toString())); } catch (Exception ignored) {}
        }
        if (list.length() == 0) append(body,label("Save titles from their details page to see them here.",16,GRAY,false));
        else posters(body,list);
    }

    private void details(JSONObject item) {
        String type = item.optString("type");
        String id = item.optString("id");
        LinearLayout body = page(item.optString("name"));
        if (!id.matches("tt[0-9]+") || !(type.equals("series") || type.equals("movie"))) {
            append(body,label("This title needs a different metadata source.",16,WHITE,false)); return;
        }
        fetch(body,BASE+"/meta/"+type+"/"+id+".json", data -> {
            JSONObject meta = data.getJSONObject("meta");
            if (!id.equals(meta.optString("id"))) throw new IllegalArgumentException();
            LinearLayout grid = stack(true);
            grid.setGravity(Gravity.TOP);
            ImageView poster = new ImageView(this);
            poster.setScaleType(ImageView.ScaleType.CENTER_CROP);
            artwork(poster,text(meta,"poster"),360);
            grid.addView(poster,dp(151),dp(226));
            LinearLayout details = stack(false);
            details.setPadding(dp(20),0,0,0);
            grid.addView(details,new LinearLayout.LayoutParams(0,WRAP,1));
            append(details,facts(meta));
            append(details,label(text(meta,"description"),15,WHITE,false));
            String cast = titles(meta,"cast");
            if (!cast.isEmpty()) append(details,label(cast,13,GRAY,false));
            LinearLayout buttons = stack(true);
            boolean series = type.equals("series");
            if (!series) append(buttons,action("Play",() -> streams(type,id,item.optString("name"))));
            String saved = "saved/"+id;
            TextView save = action(prefs.contains(saved) ? "✓  My List" : "+  My List",() -> {});
            save.setOnClickListener(v -> {
                if (prefs.contains(saved)) prefs.edit().remove(saved).apply();
                else {
                    try {
                        JSONObject summary = new JSONObject(meta,new String[]{"type","id","name","poster"});
                        prefs.edit().putString(saved,summary.toString()).apply();
                    } catch (Exception error) { toast("Unable to save this title"); }
                }
                save.setText(prefs.contains(saved) ? "✓  My List" : "+  My List");
            });
            append(buttons,save);
            append(buttons,action("Trailer",() -> {
                LinearLayout status = page("Trailer");
                View request = screen();
                TextView message = label("Looking for a trailer…",16,GRAY,false);
                append(status,message);
                io.execute(() -> {
                    try {
                        String url = trailer(meta);
                        if (url.isEmpty()) throw new IllegalArgumentException();
                        ui.post(() -> {
                            if (request != screen() || !resumed) return;
                            onBackPressed();
                            play(url,null);
                        });
                    } catch (Exception e) {
                        ui.post(() -> message.setText("No verified trailer available for this title."));
                    }
                });
            }));
            append(details,horizontal(buttons));
            append(body,grid);
            if (series) episodes(body,meta);
        });
    }

    private void episodes(LinearLayout body, JSONObject meta) {
        JSONArray videos = meta.optJSONArray("videos");
        TreeMap<Integer,TreeMap<Integer,JSONObject>> seasons = new TreeMap<>();
        if (videos != null) for (int i=0;i<videos.length();i++) {
            JSONObject ep = videos.optJSONObject(i);
            if (ep == null || text(ep,"id").isEmpty()) continue;
            int season = ep.optInt("season",-1);
            int number = ep.optInt("episode",ep.optInt("number",-1));
            if (season < 0 || number < 0) continue;
            if (!seasons.containsKey(season)) seasons.put(season,new TreeMap<>());
            seasons.get(season).put(number,ep);
        }
        if (seasons.isEmpty()) { append(body,label("No episodes listed.",16,GRAY,false)); return; }
        LinearLayout tabs = stack(true);
        LinearLayout list = stack(false);
        append(body,horizontal(tabs));
        body.addView(list);
        Integer first = seasons.ceilingKey(1);
        if (first == null) first = seasons.firstKey();
        for (int season : seasons.keySet()) {
            String title = season == 0 ? "Specials" : "Season "+season;
            Runnable load = () -> {
                list.removeAllViews();
                append(list,label(title,18,WHITE,true));
                List<JSONObject> entries = new ArrayList<>(seasons.get(season).values());
                episodePage(list,entries,0);
            };
            append(tabs,action(title,load));
            if (season == first) load.run();
        }
    }
    private void episodePage(LinearLayout list, List<JSONObject> entries, int start) {
        for (int i=start;i<Math.min(entries.size(),start+30);i++) {
            JSONObject episode = entries.get(i);
            String name = episode.optInt("episode",episode.optInt("number"))+".   "+
                episode.optString("title",episode.optString("name","Episode"));
            TextView ep = action(name+"      "+date(episode),() -> streams("series",episode.optString("id"),name));
            ep.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
            append(list,ep);
        }
        if (entries.size() > start + 30) append(list,action("More episodes",() -> {
            int index = list.getChildCount()-1;
            list.removeViewAt(index);
            episodePage(list,entries,start+30);
            list.getChildAt(index).requestFocus();
        }));
    }

    private void streams(String type, String id, String name) {
        String manifest = prefs.getString("manifest","");
        if (manifest.isEmpty()) { entry(true); return; }
        LinearLayout body = page(name);
        String key = "position/"+type+"/"+id;
        int start = prefs.getInt(key,0);
        if (start > 0) append(body,action("Resume at "+(start/60000)+" min  ·  Select to clear",() -> {
            prefs.edit().remove(key).apply();
            onBackPressed();
            streams(type,id,name);
        }));
        fetch(body,base(manifest)+"/stream/"+type+"/"+Uri.encode(id,":")+".json",data -> {
            JSONArray options = data.getJSONArray("streams");
            int matches = 0;
            for (int i=0;i<options.length() && matches<40;i++) {
                JSONObject source = options.optJSONObject(i);
                if (source == null || !https(text(source,"url"))) continue;
                String url = source.optString("url");
                String description = source.optString("title",source.optString("description",""));
                String caption = source.optString("name","Stream")+"   "+description;
                if (caption.length()>128) caption = caption.substring(0,128);
                append(body,action(caption,() -> play(url,key)));
                matches++;
            }
            if (matches == 0) {
                append(body,label("This source has no direct HTTPS stream for this title.",16,GRAY,false));
                append(body,action("Change source",() -> entry(true)));
            }
        });
    }

    private void play(String url, String key) {
        if (!https(url)) return;
        positionKey = key;
        FrameLayout page = new FrameLayout(this);
        page.setBackgroundColor(Color.BLACK);
        VideoView video = new VideoView(this);
        playing = video;
        page.addView(video,new FrameLayout.LayoutParams(MATCH,MATCH,Gravity.CENTER));
        ProgressBar wait = new ProgressBar(this);
        page.addView(wait,new FrameLayout.LayoutParams(dp(54),dp(54),Gravity.CENTER));
        show(page,true);
        MediaController controls = new MediaController(this);
        controls.setAnchorView(video);
        video.setMediaController(controls);
        video.setOnPreparedListener(player -> {
            if (playing != video) return;
            wait.setVisibility(View.GONE);
            int position = key == null ? 0 : prefs.getInt(key,0);
            if (position > 0 && position < player.getDuration()-5000) video.seekTo(position);
            if (resumed) video.start();
        });
        video.setOnCompletionListener(player -> {
            if (playing != video) return;
            if (positionKey != null) prefs.edit().remove(positionKey).apply();
            positionKey = null;
            onBackPressed();
        });
        video.setOnErrorListener((player,what,extra) -> {
            if (playing == video) {
                toast("Playback unavailable. Try another source or format.");
                onBackPressed();
            }
            return true;
        });
        video.setVideoURI(Uri.parse(url));
        video.requestFocus();
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    private void remember() {
        if (playing == null || positionKey == null) return;
        int milliseconds = playing.getCurrentPosition();
        if (milliseconds > 0 && playing.getDuration()>milliseconds+5000)
            prefs.edit().putInt(positionKey,milliseconds).apply();
    }
    private void toast(String message) { Toast.makeText(this,message,Toast.LENGTH_LONG).show(); }
    @Override public boolean onKeyDown(int code, KeyEvent event) {
        if (playing != null) {
            if (code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT) {
                playing.seekTo(Math.max(0,playing.getCurrentPosition()+(code==KeyEvent.KEYCODE_DPAD_LEFT?-10000:10000)));
                return true;
            }
            if (code==KeyEvent.KEYCODE_DPAD_CENTER || code==KeyEvent.KEYCODE_ENTER || code==KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
                if (event.getRepeatCount()==0) {
                    if (playing.isPlaying()) playing.pause(); else playing.start();
                }
                return true;
            }
        }
        return super.onKeyDown(code,event);
    }
    @Override public void onBackPressed() {
        if (playing != null) {
            remember();
            playing.stopPlayback();
            playing = null;
            positionKey = null;
            getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
        if (history.isEmpty()) finish();
        else {
            show(history.pop(),false);
            if (screen()==home) {
                ui.removeCallbacks(rotate);
                ui.postDelayed(rotate,22000);
            }
        }
    }
    @Override protected void onPause() {
        resumed = false;
        remember();
        if (playing != null) playing.pause();
        super.onPause();
    }
    @Override protected void onResume() {
        super.onResume();
        resumed = true;
    }
    @Override protected void onDestroy() {
        if (playing != null) playing.stopPlayback();
        io.shutdownNow();
        art.shutdownNow();
        ui.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
