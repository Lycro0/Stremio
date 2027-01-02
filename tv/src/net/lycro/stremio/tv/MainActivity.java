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
import android.widget.*;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.*;
import java.util.concurrent.*;
import static net.lycro.stremio.tv.Catalog.*;

public final class MainActivity extends Activity {
    private static final int WHITE = Color.WHITE, GRAY = TVTheme.SECONDARY, BG = 0xff000000, RED = TVTheme.RED;
    private static final int MATCH = -1, WRAP = -2;
    private final Handler ui = new Handler(android.os.Looper.getMainLooper());
    final ExecutorService io = Executors.newFixedThreadPool(4);
    private final ThreadPoolExecutor art = (ThreadPoolExecutor) Executors.newFixedThreadPool(3);
    private final LruCache<String,Bitmap> cache = new LruCache<String,Bitmap>(12*1024*1024) {
        protected int sizeOf(String id, Bitmap image) { return image.getByteCount(); }
    };
    private final ArrayDeque<View> history = new ArrayDeque<>();
    FrameLayout root;
    final ArrayDeque<Sheet> sheets=new ArrayDeque<>();
    private SharedPreferences prefs;
    private String viewerName;
    private Typeface regular=Typeface.DEFAULT,semibold=Typeface.DEFAULT_BOLD;
    private boolean askViewer;
    void presentPicker(View view) { show(view,false); }
    void revokeSession(String key) { accountIO.execute(() -> Account.logout(key)); }
    @Override public Object onRetainNonConfigurationInstance() { return askViewer; }
    private void profiles() { askViewer=true; recreate(); }

    private FilmSurface playing;
    TVControls controls;
    private TVCollections collections;
    private TVDownloads downloads;
    private String positionKey;
    private boolean resumed;
    private View home;
    private Runnable rotate;
    private final Random mix = new Random();

    private String token, guestManifest;
    private int syncGeneration;
    private boolean syncing;
    private final ExecutorService accountIO=Executors.newSingleThreadExecutor();
    private JSONArray addons=new JSONArray();
    private final Map<String,JSONObject> library=new LinkedHashMap<>();
    private final Map<String,JSONObject> metadata=new HashMap<>();
    private LinearLayout continueRow, extraRows;
    private Updates update;
    private boolean checking, downloading;
    private interface FeatureFeed { void add(JSONArray items); }
    private FeatureFeed features;
    private List<JSONObject> catalog=new ArrayList<>();
    private String currentVideo;
    JSONObject currentTitle;
    private final Map<String,String> nextVideos=new HashMap<>(),episodeParents=new HashMap<>();

    private void account() {
        LinearLayout body=page("Stremio account");
        if (token!=null) {
            append(body,label("Signed in   ·   "+addons.length()+" add-ons   ·   "+library.size()+" library items",17,WHITE,true));
            append(body,action("Sync add-ons and library",() -> sync(true)));
            append(body,action("Sign out on this TV",() -> signOut(true)));
            for (int i=0;i<addons.length();i++) {
                JSONObject item=addons.optJSONObject(i);
                JSONObject manifest=item==null?null:item.optJSONObject("manifest");
                if (manifest!=null) append(body,label(manifest.optString("name","Add-on"),14,GRAY,false));
            }
            return;
        }
        append(body,label("Use your Stremio login to load your library and installed streaming add-ons.",16,GRAY,false));
        Field email=new Field(this), password=new Field(this);
        email.setHint("Email");
        email.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS);
        email.setSingleLine(true);
        password.setHint("Password");
        password.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        password.setSingleLine(true);
        password.setSaveEnabled(false);
        append(body,email);
        append(body,password);
        TextView status=label("",15,GRAY,false);
        TextView submit=action("Sign in",() -> {});
        submit.setOnClickListener(v -> {
            String address=email.getText().toString().trim(), secret=password.getText().toString();
            if (address.isEmpty() || secret.isEmpty()) { status.setText("Enter your email and password."); return; }
            password.setText("");
            submit.setEnabled(false);
            status.setText("Signing in…");
            int request=++syncGeneration;
            accountIO.execute(() -> {
                try {
                    String key=Account.login(address,secret);
                    ui.post(() -> {
                        if (request!=syncGeneration || !body.isAttachedToWindow() || isDestroyed()) {
                            if (!accountIO.isShutdown()) accountIO.execute(() -> Account.logout(key));
                            return;
                        }
                        token=key;
                        if (!SessionStore.ACCOUNT.save(prefs,key)) toast("Signed in for this session only.");
                        showHome();
                        sync(true);
                    });
                } catch (Exception e) {
                    ui.post(() -> { submit.setEnabled(true); status.setText("Sign-in failed. Check your login and connection."); });
                }
            });
        });
        password.setOnEditorActionListener((v,id,event) -> { submit.performClick(); return true; });
        append(body,submit);
        append(body,status);
        email.requestFocus();
    }
    private void signOut(boolean revoke) {
        String previous=token;
        token=null;
        ++syncGeneration;
        syncing=false;
        library.clear();
        addons=new JSONArray();
        metadata.clear();
        originalLanguages.clear();
        featured.clear();served.clear();
        choices=Collections.emptyList();resumeKey="";
        nextVideos.clear();episodeParents.clear();
        cache.evictAll();
        SessionStore.ACCOUNT.clear(prefs);
        SessionStore.MDB.clear(prefs);
        SessionStore.OMDB.clear(prefs);
        if (revoke && previous!=null) accountIO.execute(() -> Account.logout(previous));
        showHome();
    }
    private void refreshLists(JSONArray records,int generation) {
        // Trakt list subscriptions can change without reinstalling the add-on.
        for(int i=0;i<records.length();i++) {
            JSONObject record=records.optJSONObject(i);
            if(record==null) continue;
            String url=record.optString("transportUrl");
            JSONObject stored=record.optJSONObject("manifest");
            if(Account.endpoint(url,"catalog")==null || (stored!=null &&
                    !url.toLowerCase(Locale.ROOT).contains("trakt") &&
                    !stored.optString("catalogs").toLowerCase(Locale.ROOT).contains("trakt") &&
                    !stored.optString("name").toLowerCase(Locale.ROOT).contains("trakt") &&
                    !stored.optString("id").toLowerCase(Locale.ROOT).contains("trakt") &&
                    stored.has("catalogs"))) continue;
            io.execute(() -> {
                try {
                    JSONObject current=json(url);
                    if(!current.has("catalogs") || current.optString("id").isEmpty() ||
                        (stored!=null && !current.optString("id").equals(stored.optString("id")))) return;
                    ui.post(() -> {
                        if(isDestroyed() || generation!=syncGeneration || records!=addons) return;
                        if(stored!=null && current.optString("catalogs").equals(stored.optString("catalogs"))) return;
                        try { record.put("manifest",current); } catch(Exception ignored) { return; }
                        loadExtraRows();
                    });
                } catch(Exception ignored) { /* Keep the account snapshot when offline. */ }
            });
        }
    }
    private void sync(boolean notify) {
        if (syncing || token==null) return;
        syncing=true;
        int generation=++syncGeneration;
        String key=token;
        accountIO.execute(() -> {
            try {
                JSONArray records=Account.addons(key);
                ui.post(() -> {
                    if (generation!=syncGeneration || isDestroyed()) return;
                    addons=records;
                    refreshLists(records,generation);
                    loadExtraRows();
                });
                JSONArray items=Account.library(key,null);
                Map<String,JSONObject> rows=new LinkedHashMap<>();
                for(int i=0;i<items.length();i++) {
                    JSONObject item=items.getJSONObject(i);
                    String id=Account.id(item);
                    if (!id.matches("tt[0-9]+") || item.isNull("name")) continue;
                    rows.put(id,item.put("id",id));
                }
                ui.post(() -> {
                    if (generation!=syncGeneration || isDestroyed()) return;
                    syncing=false;
                    library.clear();
                    library.putAll(rows);
                    resumeRow();
                    if (reloadLibrary!=null) reloadLibrary.run();
                    if (notify) toast("Stremio synced   ·   "+addons.length()+" add-ons");
                });
            } catch (Exception error) {
                ui.post(() -> {
                    if (generation!=syncGeneration || isDestroyed()) return;
                    syncing=false;
                    if (error instanceof Account.Expired) { signOut(false); toast("Session expired. Sign in again."); }
                    else toast("Couldn’t finish syncing. Retry in Account.");
                });
            }
        });
    }
    private void put(JSONObject title,Boolean saved,String video,int position,int duration,TextView button) {
        String key=token, stamp=Account.stamp();
        if (key==null) return;
        if (button!=null) button.setEnabled(false);
        accountIO.execute(() -> {
            try {
                JSONObject changed=Account.update(key,title,saved,video,position,duration,stamp);
                String id=Account.id(changed);
                changed.put("id",id);
                ui.post(() -> {
                    if (isDestroyed() || !key.equals(token)) return;
                    library.put(id,changed);
                    if (saved!=null && reloadLibrary!=null) reloadLibrary.run();
                    resumeRow();
                    if (button!=null) { button.setEnabled(true); button.setText(saved?"✓  My List":"+  My List"); }
                });
            } catch (Exception error) {
                ui.post(() -> {
                    if (isDestroyed() || !key.equals(token)) return;
                    if (button!=null) button.setEnabled(true);
                    toast("Couldn’t sync the change to Stremio.");
                });
            }
        });
    }
    private static JSONObject progress(JSONObject item) { return item==null?null:item.optJSONObject("state"); }
    private void resumeRow() {
        continueRow.removeAllViews();
        List<JSONObject> rows=new ArrayList<>();
        for (JSONObject item:library.values()) {
            JSONObject state=progress(item);
            if (state!=null && state.optInt("timeOffset")>0 && state.optInt("timeOffset")<state.optInt("duration")
                    && (!item.optBoolean("removed") || item.optBoolean("temp"))) rows.add(item);
        }
        if (rows.isEmpty()) return;
        Collections.sort(rows,(a,b) -> progress(b).optString("lastWatched").compareTo(progress(a).optString("lastWatched")));
        section(continueRow,"Continue watching",() -> pagedPosters(page("Continue watching"),new JSONArray(rows),0));
        posters(continueRow,new JSONArray(rows));
    }
    private final Set<String> served=new HashSet<>(),featured=new HashSet<>();
    private List<CatalogCursor> sources() { return CatalogCursor.installed(addons,false); }

    private void section(LinearLayout body,String name,Runnable open) {
        TextView link=navItem(name+"      ›",open);
        link.setTextSize(17);
        link.setPadding(dp(5),dp(4),dp(9),dp(4));
        link.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
        link.setTextColor(WHITE);
        append(body,link);
    }
    private void openCatalog(CatalogCursor source) {
        new CatalogView(page(source.title),source.fresh()).load();
    }
    /** Keep the scroll extent of every loaded row but only mount the visible window and its neighbors. */
    private final class CatalogView {
        final CatalogCursor cursor;
        final JSONArray all=new JSONArray();
        final LinearLayout cards=stack(false),footer=stack(false);
        final int rowHeight=dp(196);
        final Viewport observer;
        int columns,first,rendered;
        boolean loading,failed;
        CatalogView(LinearLayout body,CatalogCursor cursor) {
            this.cursor=cursor;
            if(cursor!=null) append(body,action("Surprise me",() -> {
                if(all.length()>0) details(all.optJSONObject(mix.nextInt(all.length())));
            }));
            body.addView(cards,MATCH,WRAP);
            body.addView(footer,MATCH,WRAP);
            observer=new Viewport(cards,this::render);
        }
        void load() {
            if(loading || cursor==null || cursor.exhausted) return;
            loading=true;
            failed=false;
            footer.removeAllViews();
            append(footer,label("Loading…",14,GRAY,false));
            String url=cursor.url();
            io.execute(() -> {
                try {
                    JSONArray fresh=cursor.accept(json(url).getJSONArray("metas"));
                    ui.post(() -> {
                        if(isDestroyed()) return;
                        loading=false;
                        add(fresh);
                    });
                } catch(Exception badPage) {
                    ui.post(() -> {
                        loading=false;
                        if(isDestroyed()) return;
                        failed=true;
                        footer.removeAllViews();
                        append(footer,action("Couldn’t load this page. Retry",this::load));
                    });
                }
            });
        }
        void add(JSONArray list) {
            for(int i=0;i<list.length();i++) if(list.optJSONObject(i)!=null) all.put(list.optJSONObject(i));
            footer.removeAllViews();
            if(cursor==null || cursor.exhausted)
                append(footer,label(all.length()==0?"No titles found":all.length()+" titles   ·   End",14,GRAY,false));
            observer.schedule();
        }
        void render() {
            if(cards.getWidth()==0 || isDestroyed()) return;
            if(columns==0) columns=Math.max(1,cards.getWidth()/dp(115));
            int rows=(all.length()+columns-1)/columns;
            int[] location=new int[2];
            cards.getLocationInWindow(location);
            int top=Math.max(0,-location[1]);
            int bottom=top+root.getHeight();
            int start=Math.max(0,Math.min(rows,top/rowHeight)-3);
            int end=Math.min(rows,bottom/rowHeight+4);
            // A focused row is never rebuilt when a later response arrives.
            while(first<start && cards.getChildCount()>0 && !cards.getChildAt(0).hasFocus()) {
                cards.removeViewAt(0); first++;
            }
            while(first+cards.getChildCount()>end && cards.getChildCount()>0) {
                int last=cards.getChildCount()-1;
                if(cards.getChildAt(last).hasFocus()) break;
                cards.removeViewAt(last);
            }
            if(cards.getChildCount()==0) first=start;
            while(first>start) addRow(--first,0);
            while(first+cards.getChildCount()<end) addRow(first+cards.getChildCount(),-1);
            if(rendered<all.length() && rendered%columns!=0) {
                int n=rendered/columns;
                LinearLayout partial=(LinearLayout)cards.getChildAt(n-first);
                if(n>=first && partial!=null) fill(partial,n);
            }
            rendered=all.length();
            cards.setPadding(0,first*rowHeight,0,Math.max(0,rows-first-cards.getChildCount())*rowHeight);
            if(!failed && Browsing.prefetch(bottom,rows*rowHeight,rowHeight)) load();
        }
        void addRow(int index,int slot) {
            LinearLayout row=stack(true);
            row.setGravity(Gravity.CENTER);
            row.setClipChildren(false);
            fill(row,index);
            cards.addView(row,slot,new LinearLayout.LayoutParams(MATCH,rowHeight));
        }
        void fill(LinearLayout row,int index) {
            for(int j=row.getChildCount();j<columns && index*columns+j<all.length();j++) {
                int number=index*columns+j;
                JSONObject title=all.optJSONObject(number);
                LinearLayout card=posterCard(title,true);
                card.setContentDescription((number+1)+" · "+title.optString("name"));
                row.addView(card,dp(115),rowHeight);
            }
        }
    }
    private void loadExtraRows() {
        extraRows.removeAllViews();
        if(!prefs.getBoolean("catalogs",true)) return;
        List<CatalogCursor> installed=sources();
        if(!installed.isEmpty()) section(extraRows,"All add-on catalogs",() -> {
            LinearLayout page=page("Add-on catalogs");
            for(CatalogCursor c:installed) section(page,c.title,() -> openCatalog(c));
        });
        List<CatalogCursor> rows=CatalogCursor.installed(addons,true);
        // Put configured lists before generic provider rows and their filters.
        Collections.sort(rows,(a,b) -> Boolean.compare(CatalogCursor.mixed(b.type,b.id),CatalogCursor.mixed(a.type,a.id)));
        for(CatalogCursor cursor:rows) {
            section(extraRows,cursor.title,() -> openCatalog(cursor));
            LinearLayout host=stack(false);
            host.setMinimumHeight(dp(193));
            extraRows.addView(host,MATCH,WRAP);
            FeatureFeed target=features;
            int request=syncGeneration;
            boolean[] requested={false};
            new Viewport(host,() -> {
                if(requested[0] || request!=syncGeneration || host.getParent()!=extraRows) return;
                int[] location=new int[2];
                host.getLocationInWindow(location);
                if(location[1]>root.getHeight()*2 || location[1]<-root.getHeight()) return;
                requested[0]=true;
                fetch(host,cursor.url(),data -> {
                    if(request!=syncGeneration || host.getParent()!=extraRows) return;
                    JSONArray list=cursor.accept(data.getJSONArray("metas"));
                    host.setMinimumHeight(0);
                    if(list.length()==0) {
                        for(CatalogCursor filter:installed) {
                            if(!filter.extras.isEmpty() && filter.manifest.equals(cursor.manifest)
                                && filter.type.equals(cursor.type) && filter.id.equals(cursor.id)) {
                                append(host,action("Choose a filter",() -> {
                                    LinearLayout page=page(cursor.title);
                                    for(CatalogCursor choice:installed)
                                        if(!choice.extras.isEmpty() && choice.manifest.equals(cursor.manifest)
                                            && choice.type.equals(cursor.type) && choice.id.equals(cursor.id))
                                            section(page,choice.title,() -> openCatalog(choice));
                                }));
                                return;
                            }
                        }
                    }
                    JSONArray preview=new JSONArray();
                    for(int i=0;i<Math.min(18,list.length());i++) preview.put(list.optJSONObject(i));
                    target.add(preview);
                    posters(host,preview);
                });
            });
        }
    }
    private void preference(LinearLayout body,String key,String name,boolean initial) {
        TextView option=action("",() -> {});
        Runnable updateLabel=() -> option.setText(name+"    ·    "+(prefs.getBoolean(key,initial)?"On":"Off"));
        updateLabel.run();
        option.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);
        option.setOnClickListener(v -> {
            prefs.edit().putBoolean(key,!prefs.getBoolean(key,initial)).apply();
            updateLabel.run();
        });
        append(body,option);
    }
    private void choose(LinearLayout body,String key,String title,String[] values,int initial,String unit) {
        TextView button=action("",() -> {});
        button.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);
        Runnable refresh=() -> button.setText(title+"    ·    "+values[prefs.getInt(key,initial)]+unit);
        refresh.run();
        button.setOnClickListener(v -> new Sheet.Builder(this)
                .setTitle(title).setSingleChoiceItems(values,prefs.getInt(key,initial),(d,i) -> {
                    prefs.edit().putInt(key,i).apply();
                    refresh.run();
                    d.dismiss();
                }).show());
        append(body,button);
    }
    private void languagePicker(LinearLayout body,boolean audio) {
        String[] codes={audio?"":"off","en","ja","ko","es","fr","de","zh","it","pt","ru","hi","ar","nl","pl","tr","sv","da","fi","th","id","vi"};
        String[] names=new String[codes.length];
        names[0]=audio?"Player default":"Off";
        for(int i=1;i<codes.length;i++) names[i]=Locale.forLanguageTag(codes[i]).getDisplayLanguage();
        String key=audio?"soundtrack":"subtitles", title=audio?"Fallback audio":"Subtitles";
        TextView button=action("",() -> {});
        button.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);
        Runnable refresh=() -> {
            String code=TVPlayback.language(prefs.getString(key,codes[0]));
            int i=Arrays.asList(codes).indexOf(code);
            button.setText(title+"    ·    "+(i>=0?names[i]:code));
        };
        refresh.run();
        button.setOnClickListener(v -> new Sheet.Builder(this)
                .setTitle(title).setSingleChoiceItems(names,Arrays.asList(codes).indexOf(TVPlayback.language(prefs.getString(key,codes[0]))),(d,i) -> {
                    prefs.edit().putString(key,codes[i]).apply();
                    refresh.run();
                    d.dismiss();
                }).show());
        append(body,button);
    }
    private void settings() {
        LinearLayout layout=stack(true);
        layout.setPadding(dp(38),dp(22),dp(38),dp(22));
        layout.setGravity(Gravity.TOP);
        layout.setBackground(new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,new int[]{0xff15151a,0xff08080a}));
        LinearLayout menu=stack(false);
        ScrollView side=new ScrollView(this);
        side.addView(menu);
        layout.addView(side,dp(254),MATCH);
        ScrollView scroll=new ScrollView(this);
        LinearLayout body=stack(false);
        body.setPadding(dp(28),0,0,dp(24));
        scroll.addView(body);
        layout.addView(scroll,new LinearLayout.LayoutParams(0,MATCH,1));
        TextView back=action("‹  Back",this::onBackPressed);
        append(menu,back);
        append(menu,label("Settings",28,WHITE,true));
        append(menu,label(viewerName,16,GRAY,false));
        String[] groups={"Home & Clips","Playback","Audio & subtitles","Profiles & account","Sources & ratings","Privacy & updates","Remote help"};
        int[] active={-1};
        for (int i=0;i<groups.length;i++) {
            int index=i;
            TextView tab=action(groups[i],() -> {});
            tab.setGravity(Gravity.CENTER_VERTICAL|Gravity.START);
            tab.setOnClickListener(v -> {
                if(active[0]!=index) {
                    if (active[0]>=0) ((TextView)menu.getChildAt(active[0]+3)).setText(groups[active[0]]);
                    tab.setText("▍ "+groups[index]);
                    active[0]=index;
                    body.removeAllViews();
                    append(body,label(groups[index],24,WHITE,true));
                    settingsGroup(body,index);
                    scroll.scrollTo(0,0);
                }
            });
            append(menu,tab);
        }
        show(layout,true);
        menu.getChildAt(3).performClick();
        menu.getChildAt(3).requestFocus();
    }
    private void settingsGroup(LinearLayout body,int index) {
        switch (index) {
            case 0:
                preference(body,"autoplay","Home and title trailers",true);
                preference(body,"muted","Mute all trailers",false);
                preference(body,"rotate","Rotate Home titles",true);
                preference(body,"repeatClip","Repeat current clip instead of advancing",false);
                preference(body,"fill","Fill screen in Clips",false);
                preference(body,"catalogs","Show installed catalogs on Home",true);
                preference(body,"synopsis","Show Home descriptions",true);
                preference(body,"spoilers","Hide episode previews",false);
                append(body,label("Reload Home to apply changes to rows and descriptions.",14,GRAY,false));
                break;
            case 1:
                preference(body,"remember","Remember player changes",true);
                append(body,action("Downloads",downloads::show));
                preference(body,"autonext","Offer the next episode",true);
                preference(body,"segments","Show skip prompts from TheIntroDB",true);
                preference(body,"autoskip","Auto-skip intros and recaps",false);
                choose(body,"rate","Default speed",TVControls.RATES,2,"×");
                choose(body,"step","Seek distance",TVControls.STEPS,1," seconds");
                preference(body,"seekImages","Preview frames while seeking online",false);
                choose(body,"hide","Hide controls after",TVControls.DELAYS,1," seconds");
                choose(body,"visionMode","Dolby Vision",VideoPolicy.MODES,0,"");
                choose(body,"filter","GPU upscaling",FilmSurface.FILTERS,0,"");
                choose(body,"aspect","Aspect ratio",FilmSurface.SCALES,FilmSurface.aspect(prefs),"");
                preference(body,"external","Use an external player",false);
                append(body,label("An external player receives the full stream address and controls playback and progress.",14,GRAY,false));
                break;
            case 2:
                preference(body,"original","Prefer original audio",true);
                languagePicker(body,true);
                languagePicker(body,false);
                preference(body,"playerMuted","Mute full videos",false);
                choose(body,"font0","Subtitle size",FilmSurface.SIZES,2,"");
                choose(body,"font1","Secondary subtitle size",FilmSurface.SIZES,1,"");
                choose(body,"captionStyle","Subtitle style",FilmSurface.STYLES,0,"");
                break;
            case 3:
                append(body,action("Switch or manage profiles",this::profiles));
                append(body,action(token==null?"Sign in to Stremio":"Stremio account",this::account));
                append(body,label("Each viewer has separate settings and sign-in. Profiles that use the same account share its Stremio library and progress.",15,GRAY,false));
                break;
            case 4:
                append(body,action("Streaming add-ons",() -> entry(true)));
                preference(body,"smart","Prefer cached and high resolution streams",true);
                preference(body,"reviews","Rotten Tomatoes ratings and trailers",true);
                preference(body,"metadata","TVmaze ratings and cast portraits",true);
                preference(body,"tmdb","TMDB audience scores",true);
                append(body,action("Connect ratings services",this::ratingKeys));
                append(body,action("TVmaze   ·   CC BY-SA",() -> browse("https://www.tvmaze.com/api")));
                break;
            case 5:
                preference(body,"history","Remember searches",false);
                append(body,action("Clear recent searches",() -> { prefs.edit().remove("searches").apply(); toast("Searches cleared"); }));
                append(body,action("Clear artwork cache",() -> { cache.evictAll(); toast("Artwork cache cleared"); }));
                preference(body,"updates","Automatically check for updates",true);
                append(body,action("Check for updates",() -> checkUpdates(true)));
                append(body,label("Stremio TV   ·   5.1.2",14,GRAY,false));
                break;
            case 6:
                for(String tip:new String[]{"OK    Show controls or use a skip prompt","Left / Right    Seek when controls are hidden","Play / Pause    Toggle playback","Up    Focus the timeline above the controls","Hold Left / Right    Preview faster jumps, release to seek","Menu    Playback tools and sleep timer","Back    Return to the previous screen","Press OK on a category, then Right to edit settings."}) {
                    TextView text=label(tip,16,WHITE,false);
                    text.setPadding(0,dp(10),0,dp(10));
                    append(body,text);
                }
        }
    }
    private void checkUpdates(boolean manual) {
        if (checking || downloading || (!manual && (!prefs.getBoolean("updates",true)
                || System.currentTimeMillis()-prefs.getLong("checked",0)<21600000L))) return;
        checking=true;
        io.execute(() -> {
            try {
                Updates candidate=Updates.check(this);
                ui.post(() -> {
                    checking=false;
                    if (isDestroyed()) return;
                    prefs.edit().putLong("checked",System.currentTimeMillis()).apply();
                    update=candidate;
                    if (candidate==null) { if (manual) toast("You’re up to date."); return; }
                    if (resumed && playing==null) new Sheet.Builder(this)
                        .setTitle("Stremio "+candidate.version)
                        .setMessage("Download and verify the new TV app? Your device will ask before installing it.")
                        .setNegativeButton("Later",null)
                        .setPositiveButton("Download",(d,w) -> downloadUpdate()).show();
                });
            } catch (Exception e) { ui.post(() -> { checking=false; if (manual) toast("Couldn’t check for updates."); }); }
        });
    }
    private void downloadUpdate() {
        if (downloading || update==null) return;
        downloading=true;
        toast("Downloading Stremio…");
        io.execute(() -> {
            try {
                update.download(this);
                ui.post(() -> {
                    downloading=false;
                    if (!resumed || isDestroyed()) return;
                    try {
                        if (android.os.Build.VERSION.SDK_INT>=26 && !getPackageManager().canRequestPackageInstalls()) {
                            toast("Allow installation from Stremio TV, then return to install.");
                            try {
                                startActivityForResult(new android.content.Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                        Uri.parse("package:"+getPackageName())),500);
                                return;
                            } catch (android.content.ActivityNotFoundException ignored) {}
                        }
                        startActivity(Updates.installer(this));
                    } catch (Exception denied) { toast("Allow installs from Stremio TV in device settings and retry."); }
                });
            } catch (Exception e) { ui.post(() -> { downloading=false; toast("Download or verification failed. Try again."); }); }
        });
    }

    @Override protected void onActivityResult(int request,int result,android.content.Intent data) {
        super.onActivityResult(request,result,data);
        if (request!=500 || android.os.Build.VERSION.SDK_INT<26) return;
        try {
            if (getPackageManager().canRequestPackageInstalls()) startActivity(Updates.installer(this));
            else toast("Allow installs from Stremio TV to update.");
        } catch (Exception e) { toast("Check for updates again to retry."); }
    }

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        try {
            regular=Typeface.createFromAsset(getAssets(),"PlusJakartaSans.ttf");
            semibold=android.os.Build.VERSION.SDK_INT>=28?Typeface.create(regular,650,false):Typeface.create(regular,Typeface.BOLD);
        } catch(RuntimeException unsupportedFont) { /* Older Fire OS images use the system fallback. */ }
        root = new FrameLayout(this);
        root.getViewTreeObserver().addOnGlobalFocusChangeListener((old,focused) -> {
            if(focused!=null && android.os.Build.VERSION.SDK_INT>=26) focused.setDefaultFocusHighlightEnabled(false);
            if(focused!=null) {
                Viewport.reveal(focused,dp(12));
                focused.postOnAnimation(() -> Viewport.reveal(focused,dp(12)));
            }
        });
        root.setBackgroundColor(BG);
        setContentView(root);
        new TVProfiles(this).start(Boolean.TRUE.equals(getLastNonConfigurationInstance()));
    }
    void openViewer(SharedPreferences prefs,String name) {
        this.prefs=prefs;
        viewerName=name;
        collections=new TVCollections(this,prefs);
        downloads=new TVDownloads(this,prefs,io);
        token=SessionStore.ACCOUNT.load(prefs);
        guestManifest=SessionStore.SOURCE.load(prefs);
        if (prefs.contains("manifest")) {
            guestManifest=prefs.getString("manifest",null);
            if (guestManifest!=null) SessionStore.SOURCE.save(prefs,guestManifest);
            prefs.edit().remove("manifest").apply();
        }
        if (guestManifest==null) prefs.edit().remove("provider").apply();
        showHome();
        sync(false);
        checkUpdates(false);
    }

    int dp(int size) { return Math.round(size * getResources().getDisplayMetrics().density); }
    LinearLayout stack(boolean across) {
        LinearLayout view = new LinearLayout(this);
        view.setOrientation(across ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
        if (across) view.setGravity(Gravity.CENTER_VERTICAL);
        return view;
    }
    TextView label(String value, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        view.setTypeface(bold?semibold:regular);
        view.setLineSpacing(0,1.1f);
        return view;
    }
    GradientDrawable panel(int color, boolean focused) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(dp(8));
        bg.setStroke(focused?dp(2):1,focused?RED:0x26ffffff);
        return bg;
    }
    TextView action(String name, Runnable fn) {
        TextView button = label(name, 15, WHITE, true);
        button.setGravity(Gravity.CENTER);
        button.setPadding(dp(14),dp(10),dp(14),dp(10));
        button.setMinHeight(dp(44));
        button.setFocusable(true);
        button.setClickable(true);
        TVTheme.actionState(this,button,false);
        button.setOnFocusChangeListener((v,f) -> TVTheme.actionState(this,button,f));
        button.setOnClickListener(v -> fn.run());
        return button;
    }
    void append(LinearLayout parent, View child) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(parent.getOrientation() == LinearLayout.VERTICAL ? MATCH : WRAP, WRAP);
        p.setMargins(0,dp(4),dp(8),dp(4));
        parent.addView(child,p);
    }
    private HorizontalScrollView horizontal(LinearLayout row) {
        HorizontalScrollView scroll = new HorizontalScrollView(this);
        scroll.setSmoothScrollingEnabled(false);
        scroll.setHorizontalScrollBarEnabled(false);
        scroll.setFocusable(false);
        scroll.addView(row);
        return scroll;
    }
    private View screen() { return root.getChildAt(0); }
    private void show(View next, boolean push) {
        while (!sheets.isEmpty()) sheets.getLast().dismiss();
        if (push && screen() != null) {
            View focused = root.findFocus();
            if (focused != null && focused.getId() == View.NO_ID) focused.setId(View.generateViewId());
            screen().setTag(focused == null ? 0 : focused.getId());
            history.push(screen());
        }
        root.removeAllViews();
        root.addView(next, MATCH, MATCH);
        if(playing==null) TVTheme.transition(next);
        if (next.getTag() instanceof Integer) {
            int lastFocus = (Integer)next.getTag();
            View previous = next.findViewById(lastFocus);
            if (previous != null && !previous.requestFocus()) previous.requestFocusFromTouch();
        }
    }
    LinearLayout page(String title) {
        ScrollView scroll = new ScrollView(this);
        scroll.setSmoothScrollingEnabled(false);
        scroll.setVerticalScrollBarEnabled(false);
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
    void artwork(ImageView target, String url, int width) {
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
                    if (isDestroyed() || (!host.isAttachedToWindow() && history.isEmpty())) return;
                    host.removeView(loading);
                    try { callback.done(response); }
                    catch (Exception e) { append(host,label("Source returned incomplete data.",15,GRAY,false)); }
                });
            } catch (Exception e) {
                ui.post(() -> {
                    if (isDestroyed() || (!host.isAttachedToWindow() && history.isEmpty())) return;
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
        for (String value : new String[]{date(title),text(title,"runtime")}) {
            if (!value.isEmpty()) {
                TextView fact=label("  "+value,14,GRAY,false);
                fact.setSingleLine(true);
                fact.setEllipsize(TextUtils.TruncateAt.END);
                append(row,fact);
            }
        }
        JSONArray tags=title.optJSONArray("genres");
        for(int i=0;tags!=null && i<Math.min(tags.length(),2);i++) {
            String tag=tags.optString(i);
            TextView chip=navItem(tag,() -> openCatalog(CatalogCursor.top(title.optString("type"),"genre="+Uri.encode(tag))));
            chip.setMinHeight(0);
            chip.setPadding(dp(6),0,dp(6),0);
            append(row,chip);
        }
        return row;
    }
    private TextView navItem(String name,Runnable route) {
        TextView item=action(name,route);
        item.setTextSize(14);
        item.setPadding(dp(11),dp(6),dp(11),dp(6));
        item.setMinHeight(dp(37));
        item.setBackgroundColor(Color.TRANSPARENT);
        item.setTextColor(GRAY);
        item.setOnFocusChangeListener((v,f) -> {
            item.setBackground(f?TVTheme.rounded(this,0x38ffffff,8,true):null);
            item.setTextColor(f?WHITE:GRAY);
        });
        return item;
    }
    private void spotlight() {
        ArrayList<JSONObject> recent=new ArrayList<>(catalog);
        Collections.sort(recent,(a,b) -> b.optString("released").compareTo(a.optString("released")));
        pagedPosters(page("New & Hot"),new JSONArray(recent),0);
    }
    private void showHome() {
        reloadLibrary=null;
        history.clear();
        if (rotate != null) ui.removeCallbacks(rotate);
        art.getQueue().clear();
        ScrollView scroll = new ScrollView(this);
        scroll.setSmoothScrollingEnabled(false);
        scroll.setVerticalScrollBarEnabled(false);
        home = scroll;
        LinearLayout body = stack(false);
        scroll.addView(body);
        body.setPadding(dp(16),0,dp(16),dp(36));
        body.setClipToPadding(false);
        LinearLayout nav=stack(true);
        nav.setPadding(dp(6),0,0,0);
        ImageView mark=new ImageView(this);
        mark.setImageResource(R.drawable.home_mark);
        mark.setContentDescription("Stremio");
        nav.addView(mark,dp(30),dp(30));
        nav.addView(TVTheme.tab(this,"Home",true,this::showHome));
        nav.addView(TVTheme.tab(this,"Discover",false,this::discover));
        nav.addView(TVTheme.tab(this,"Clips",false,this::clips));
        nav.addView(TVTheme.tab(this,"My List",false,this::library));
        nav.addView(new View(this),new LinearLayout.LayoutParams(0,1,1));
        TextView search=navItem("Search films and series",() -> entry(false));
        search.setTextSize(12);
        search.setSingleLine(true);
        search.setEllipsize(TextUtils.TruncateAt.END);
        TVTheme.glyph(this,search,R.drawable.ic_search,0xffcbcbce);
        search.setBackground(TVTheme.rounded(this,0xff161618,9,false));
        search.setOnFocusChangeListener((v,f) -> v.setBackground(TVTheme.rounded(this,f?0xff303034:0xff161618,9,f)));
        nav.addView(search,new LinearLayout.LayoutParams(dp(185),dp(34)));
        nav.addView(new View(this),new LinearLayout.LayoutParams(0,1,1));
        nav.addView(TVTheme.tab(this,token==null?"Sign in":"Account",false,this::account));
        nav.addView(TVTheme.icon(this,R.drawable.ic_settings,"Settings",this::settings));
        nav.addView(TVTheme.icon(this,R.drawable.ic_person,"Profiles",this::profiles));
        nav.addView(TVTheme.icon(this,R.drawable.ic_more_horizontal,"Sources",() -> entry(true)));
        HorizontalScrollView bar=horizontal(nav);
        bar.setFillViewport(true);
        body.addView(bar,MATCH,dp(52));
        FrameLayout hero=new FrameLayout(this);
        int height=Math.max(246,Math.min(420,getResources().getConfiguration().screenHeightDp*56/100));
        LinearLayout.LayoutParams full=new LinearLayout.LayoutParams(MATCH,dp(height));
        full.setMargins(-dp(16),0,-dp(16),0);
        body.addView(hero,full);
        PreviewBox box=new PreviewBox(this,io,prefs,false);
        hero.addView(box,MATCH,MATCH);
        ImageView scene=box.art;
        View shade = new View(this);
        shade.setBackground(new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,new int[]{BG,0xf5000000,0x9a000000,0x10000000,0x00000000}));
        hero.addView(shade,MATCH,MATCH);
        View fade=new View(this);
        fade.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{0,0,0,0,0xfb000000}));
        hero.addView(fade,MATCH,MATCH);
        LinearLayout info = stack(false);
        info.setGravity(Gravity.CENTER_VERTICAL);
        info.setPadding(dp(46),0,dp(6),0);
        hero.addView(info,(int)(getResources().getDisplayMetrics().widthPixels*.56),MATCH);
        FrameLayout identity=new FrameLayout(this);
        TextView header=label("Discover films and series",30,WHITE,true);
        header.setMaxLines(1);
        header.setEllipsize(TextUtils.TruncateAt.END);
        identity.addView(header,new FrameLayout.LayoutParams(MATCH,WRAP,Gravity.CENTER_VERTICAL));
        ImageView logo=new ImageView(this);
        logo.setScaleType(ImageView.ScaleType.FIT_START);
        identity.addView(logo,dp(250),MATCH);
        info.addView(identity,MATCH,dp(height<280?50:73));
        FrameLayout tags=new FrameLayout(this);
        info.addView(tags,MATCH,dp(38));
        TextView copy=label("Browse popular titles or search by name.",13,0xffe8e8ea,false);
        copy.setMaxLines(height<280?2:3);
        copy.setEllipsize(TextUtils.TruncateAt.END);
        append(info,copy);
        LinearLayout actions=stack(true);
        LinearLayout dots=stack(true);
        FrameLayout.LayoutParams placement=new FrameLayout.LayoutParams(WRAP,WRAP,Gravity.BOTTOM|Gravity.END);
        placement.setMargins(0,0,dp(188),dp(32));
        hero.addView(dots,placement);
        List<JSONObject> pool=new ArrayList<>();
        catalog=pool;
        HeroDeck deck=new HeroDeck(featured);
        LinearLayout save=stack(true);
        Runnable showDetails=() -> { if(deck.current()!=null) details(deck.current()); };
        TextView detailsButton=action("Details",showDetails);

        TextView play=TVTheme.primary(this,"Watch now",() -> {
            JSONObject item=deck.current();
            if(item==null) return;
            if("series".equals(item.optString("type"))) { details(item);return; }
            String id=Account.id(item);
            if(!metadata.containsKey(id)) metadata.put(id,item);
            streams("movie",id,item.optString("name"));
        });
        append(actions,play);
        append(actions,detailsButton);
        actions.addView(save);
        append(info,horizontal(actions));
        LinearLayout navigation=stack(true);
        FrameLayout.LayoutParams navPlace=new FrameLayout.LayoutParams(WRAP,WRAP,Gravity.END|Gravity.BOTTOM);
        navPlace.setMargins(0,0,dp(8),dp(10));
        hero.addView(navigation,navPlace);
        box.firstFrame=() -> {
            ui.removeCallbacks(rotate);
            ui.postDelayed(rotate,22000);
        };
        class Rotation implements Runnable,FeatureFeed {
            final ArrayDeque<CatalogCursor> pages=new ArrayDeque<>();
            boolean fetching;
            Rotation() {
                pages.add(CatalogCursor.top("movie",""));
                pages.add(CatalogCursor.top("series",""));
            }
            void select() {
                JSONObject t=deck.current();
                header.setText(t.optString("name"));
                logo.setImageDrawable(null);
                header.setVisibility(View.VISIBLE);
                loadTitleLogo(t,logo,header);
                TVTheme.progress(MainActivity.this,dots,deck.position(),pool.size());
                copy.setText(text(t,"description"));
                tags.removeAllViews();
                LinearLayout facts=facts(t);
                tags.addView(facts);
                copy.setVisibility(prefs.getBoolean("synopsis",true)?View.VISIBLE:View.GONE);
                artwork(scene,text(t,"background"),1280);
                boolean restore=save.hasFocus() || tags.hasFocus();
                save.removeAllViews();
                append(save,saveButton(t));
                if(restore) detailsButton.requestFocus();
                box.bind(t,review -> {
                    if(review.critics.isEmpty() || deck.current()!=t) return;
                    TextView score=label(review.critics,13,WHITE,true);
                    TVTheme.glyph(MainActivity.this,score,R.drawable.critics,WHITE);
                    score.getCompoundDrawables()[0].setTintList(null);
                    facts.addView(score,Math.min(2,facts.getChildCount()));
                });
                ui.removeCallbacks(this);
                ui.postDelayed(this,22000);
            }
            void advance(int step,boolean manual) {
                if(deck.move(step,pool,library.keySet())) { select();return; }
                if(step<0) { if(manual) toast("First title");return; }
                if(fetching) return;
                if(pages.isEmpty()) { if(manual) toast("End of featured titles");return; }
                fetching=true;
                CatalogCursor page=pages.remove();
                io.execute(() -> {
                    try {
                        JSONArray fresh=page.accept(json(page.url()).getJSONArray("metas"));
                        ui.post(() -> {
                            if(isDestroyed() || home!=scroll) return;
                            fetching=false;
                            if(!page.exhausted) pages.add(page);
                            Browsing.add(pool,fresh,-1,mix);
                            advance(1,manual);
                        });
                    } catch(Exception e) { ui.post(() -> {
                        fetching=false;
                        if(home==scroll && !isDestroyed()) advance(1,manual);
                    }); }
                });
            }
            public void add(JSONArray items) {
                if(home!=scroll) return;
                Browsing.add(pool,items,-1,mix);
                if(deck.current()==null && !pool.isEmpty()) advance(1,false);
            }
            public void run() {
                if(home!=scroll) return;
                if(resumed && screen()==home && sheets.isEmpty() && prefs.getBoolean("rotate",true)
                        && scroll.getScrollY()<dp(height/2)) advance(1,false);
                else ui.postDelayed(this,22000);
            }
        }
        Rotation rotation=new Rotation();
        features=rotation;
        rotate=rotation;
        navigation.addView(TVTheme.icon(this,R.drawable.ic_chevron_back,"Previous feature",() -> rotation.advance(-1,true)));
        View forward=TVTheme.icon(this,R.drawable.ic_chevron_back,"Next feature",() -> rotation.advance(1,true));
        forward.setRotation(180);
        navigation.addView(forward);
        append(navigation,sound(box));
        LinearLayout chips=stack(true);
        append(chips,navItem("Series",() -> openCatalog(CatalogCursor.top("series",""))));
        append(chips,navItem("Films",() -> openCatalog(CatalogCursor.top("movie",""))));
        append(chips,navItem("New & Hot",this::spotlight));
        append(chips,navItem("Categories   ▾",this::discover));
        append(chips,navItem("Downloads",downloads::show));
        append(chips,navItem("Collections",collections::show));
        append(body,horizontal(chips));
        continueRow=stack(false);
        body.addView(continueRow);
        resumeRow();
        // Some launchers leave the window in touch mode. The first remote
        // direction should move the highlight instead of just acquiring one.
        View homeButton = nav.getChildAt(1);
        homeButton.setId(View.generateViewId());
        detailsButton.setId(View.generateViewId());
        homeButton.setNextFocusDownId(detailsButton.getId());
        detailsButton.setNextFocusUpId(homeButton.getId());
        homeButton.setFocusableInTouchMode(true);
        show(scroll,false);
        homeButton.requestFocus();
        extraRows=stack(false);
        body.addView(extraRows);
        loadExtraRows();
        for (String type : new String[]{"movie","series"}) {
            CatalogCursor category=CatalogCursor.top(type,"");
            section(body,category.title,() -> openCatalog(category));
            LinearLayout host = stack(false);
            body.addView(host,MATCH,WRAP);
            fetch(host,BASE+"/catalog/"+type+"/top.json", response -> {
                if (home != scroll) return;
                JSONArray list = response.getJSONArray("metas");
                posters(host,list);
                features.add(list);
            });
        }
    }
    private float progressFraction(JSONObject state) {
        if(state==null) return 0;
        int duration=state.optInt("duration"),offset=state.optInt("timeOffset");
        return offset>0 && duration>offset?(float)offset/duration:0;
    }
    private LinearLayout posterCard(JSONObject title,boolean grid) {
        LinearLayout card=stack(false);
        card.setGravity(Gravity.CENTER);
        card.setPadding(dp(5),dp(5),dp(5),dp(5));
        card.setFocusable(true);
        card.setOnClickListener(v -> details(title));
        String url=text(title,"poster");
        ImageView poster=new TileArtwork(this,grid?url:null,progressFraction(progress(library.get(Account.id(title)))));
        TVTheme.poster(this,card);
        card.addView(poster,dp(105),dp(157));
        TextView name=label(title.optString("name"),12,0xffededf1,true);
        name.setGravity(Gravity.CENTER);
        name.setSingleLine();
        name.setEllipsize(TextUtils.TruncateAt.END);
        card.addView(name,dp(105),dp(26));
        return card;
    }
    private void posters(LinearLayout body, JSONArray list) {
        if (list.length() == 0) { append(body,label("No titles found.",15,GRAY,false)); return; }
        LinearLayout row = stack(true);
        HorizontalScrollView rail = horizontal(row);
        body.addView(rail);
        // Keep at most the visible posters and two neighbours on either side
        // referenced by a row on low-memory sticks.
        List<String> urls = new ArrayList<>();
        for (int i=0;i<list.length();i++) {
            JSONObject title = list.optJSONObject(i);
            if (title == null) continue;
            LinearLayout card=posterCard(title,false);
            urls.add(text(title,"poster"));
            row.addView(card);
        }
        Runnable visible = () -> {
            if (isDestroyed() || !rail.isShown() || playing!=null) return;
            boolean onScreen=rail.getGlobalVisibleRect(new android.graphics.Rect());
            int left = rail.getScrollX() - dp(230), right = rail.getScrollX() + rail.getWidth() + dp(230);
            for (int i=0;i<row.getChildCount();i++) {
                LinearLayout card = (LinearLayout)row.getChildAt(i);
                ImageView image = (ImageView)card.getChildAt(0);
                if (!onScreen || card.getRight()<left || card.getLeft()>right) {
                    if(image.getTag()!=null) { image.setTag(null);image.setImageDrawable(null); }
                } else if (image.getTag()==null) artwork(image,urls.get(i),235);
            }
        };
        new Viewport(rail,visible);
    }
    private void entry(boolean source) {
        LinearLayout body = page(source ? "Streaming source" : "Search");
        Field box = new Field(this);
        box.setSingleLine();
        box.setTextSize(18);
        box.setInputType(InputType.TYPE_CLASS_TEXT | (source ? InputType.TYPE_TEXT_VARIATION_URI : InputType.TYPE_TEXT_FLAG_CAP_WORDS));
        if (source) {
            box.setSaveEnabled(false);
            box.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        }
        box.setHint(source ? "https://…/manifest.json" : "Film or series title");
        if (source && token!=null) {
            append(body,label("Streams come from your installed Stremio add-ons.",16,GRAY,false));
            append(body,action("Account and add-ons",this::account));
            return;
        }
        if (source) {
            append(body,action("Sign in with Stremio instead",this::account));
            append(body,label("Use a trusted Stremio add-on with direct HTTPS streams. It receives the ID when you request sources. Saved only on this TV.",15,GRAY,false));
            append(body,label("Current source   ·   "+prefs.getString("provider","None configured"),16,WHITE,true));
        }
        append(body,box);
        LinearLayout results = stack(false);
        Runnable submit = () -> {
            String value = box.getText().toString().trim();
            if (value.isEmpty()) { box.requestFocus(); return; }
            if (!source && prefs.getBoolean("history",false)) {
                Set<String> queries=new LinkedHashSet<>(prefs.getStringSet("searches",Collections.emptySet()));
                if (queries.size()>=10) queries.remove(queries.iterator().next());
                queries.add(value);
                prefs.edit().putStringSet("searches",queries).apply();
            }
            results.removeAllViews();
            LinearLayout session = stack(false);
            results.addView(session);
            if (source) {
                if (!https(value) || Account.endpoint(value,"stream/movie/tt1")==null) {
                    append(session,label("Enter an HTTPS manifest address ending in /manifest.json.",16,WHITE,false));
                    return;
                }
                fetch(session,value, data -> {
                    if (!session.isShown()) return;
                    if (!data.getJSONArray("resources").toString().contains("\"stream\"")) {
                        append(session,label("This add-on doesn’t provide streams.",15,GRAY,false)); return;
                    }
                    String name = data.getString("name");
                    guestManifest=value;
                    prefs.edit().putString("provider",name).apply();
                    toast("Added "+name+(SessionStore.SOURCE.save(prefs,value)?"":" for this session only"));
                    onBackPressed();
                });
            } else {
                for (String type : new String[]{"movie","series"}) {
                    section(session,type.equals("movie")?"Films":"Series",() -> openCatalog(CatalogCursor.top(type,"search="+Uri.encode(value))));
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
        if (source && guestManifest!=null) append(body,action("Remove source",() -> {
            guestManifest=null;
            SessionStore.SOURCE.clear(prefs);
            prefs.edit().remove("provider").apply();
            onBackPressed();
        }));
        if (!source && prefs.getBoolean("history",false)) {
            LinearLayout recent=stack(true);
            for (String query:prefs.getStringSet("searches",Collections.emptySet())) append(recent,action(query,() -> searchFor(query)));
            append(body,horizontal(recent));
        }
        body.addView(results);
        box.requestFocus();
    }

    private void discover() {
        LinearLayout body=page("Discover");
        LinearLayout types=stack(true), genres=stack(true), results=stack(false);
        append(body,horizontal(types));
        append(body,horizontal(genres));
        body.addView(results);
        String[] type={"movie"}, genre={""};
        Runnable reload=() -> {
            results.removeAllViews();
            String selected=type[0];
            String filter=genre[0].isEmpty()?"":"genre="+Uri.encode(genre[0]);
            CatalogCursor cursor=CatalogCursor.top(selected,filter);
            section(results,(selected.equals("movie")?"Films":"Series")+"    ·    "+(genre[0].isEmpty()?"All genres":genre[0]),() -> openCatalog(cursor));
            new CatalogView(results,cursor).load();
        };
        for(CatalogCursor source:sources()) append(genres,navItem(source.title,() -> openCatalog(source)));
        for (String kind:new String[]{"movie","series"}) append(types,action(kind.equals("movie")?"Films":"Series",() -> {
            type[0]=kind;
            reload.run();
        }));
        for (String tag:new String[]{"","Action","Adventure","Animation","Comedy","Crime","Documentary","Drama","Family","Fantasy","History","Horror","Mystery","Romance","Sci-Fi","Thriller","War","Western"})
            append(genres,action(tag.isEmpty()?"All genres":tag,() -> {
                genre[0]=tag;
                reload.run();
            }));
        reload.run();
    }

    void pagedPosters(LinearLayout host,JSONArray items,int offset) {
        new CatalogView(host,null).add(items);
    }

    private Runnable reloadLibrary;
    private void library() {
        LinearLayout body = page("My List");
        LinearLayout choices=stack(true), results=stack(false);
        String[] type={""};
        boolean[] alpha={false};
        Runnable reload=() -> {
            results.removeAllViews();
            List<JSONObject> all=new ArrayList<>();
            if (token!=null) all.addAll(library.values());
            else for (Map.Entry<String,?> item:prefs.getAll().entrySet()) {
                if (!item.getKey().startsWith("saved/")) continue;
                try { all.add(new JSONObject(item.getValue().toString())); } catch (Exception ignored) {}
            }
            List<JSONObject> selected=Browsing.selection(all,type[0],alpha[0]);
            String label=type[0].isEmpty()?"All titles":type[0].equals("movie")?"Films":"Series";
            append(results,label(label+"    ·    "+selected.size()+(alpha[0]?"    ·    A–Z":""),16,WHITE,true));
            if (selected.isEmpty()) append(results,label(syncing?"Syncing…":all.isEmpty()?"Save titles from their details page to see them here.":"No matching titles.",16,GRAY,false));
            else {
                LinearLayout host=stack(false);
                results.addView(host);
                pagedPosters(host,new JSONArray(selected),0);
            }
        };
        for (String kind:new String[]{"","movie","series"}) append(choices,action(kind.isEmpty()?"All":kind.equals("movie")?"Films":"Series",() -> {
            type[0]=kind;
            reload.run();
        }));
        TextView sort=action("Sort A–Z",() -> {});
        sort.setOnClickListener(v -> {
            alpha[0]=!alpha[0];
            sort.setText(alpha[0]?"Default order":"Sort A–Z");
            reload.run();
        });
        append(choices,sort);
        append(choices,action("Collections",collections::show));
        append(choices,action("Downloads",downloads::show));
        if (token!=null) append(choices,action("Sync library",() -> sync(true)));
        append(body,horizontal(choices));
        body.addView(results);
        reloadLibrary=reload;
        reload.run();
    }

    private TextView sound(PreviewBox box) {
        TextView button=action(prefs.getBoolean("muted",false)?"Unmute":"Mute",() -> {});
        button.setOnClickListener(v -> {
            boolean muted=!prefs.getBoolean("muted",false);
            prefs.edit().putBoolean("muted",muted).apply();
            box.sound();
            button.setText(muted?"Unmute":"Mute");
        });
        button.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            public void onViewAttachedToWindow(View v) { button.setText(prefs.getBoolean("muted",false)?"Unmute":"Mute"); }
            public void onViewDetachedFromWindow(View v) {}
        });
        return button;
    }
    private void browse(String url) {
        try { startActivity(new android.content.Intent(android.content.Intent.ACTION_VIEW,Uri.parse(url))); }
        catch (Exception e) { toast("Install a browser to open reviews on your TV."); }
    }
    private void score(LinearLayout row,String caption,String link,int icon) {
        TextView button=action(caption,() -> browse(link));
        button.setPadding(dp(7),dp(4),dp(7),dp(4));
        android.graphics.drawable.Drawable image=getDrawable(icon);
        image.setBounds(0,0,dp(icon==R.drawable.imdb?34:18),dp(18));
        button.setCompoundDrawablePadding(dp(5));
        button.setCompoundDrawables(image,null,null,null);
        append(row,button);
    }
    private TextView saveButton(JSONObject meta) {
        String id=Account.id(meta), key="saved/"+id;
        TextView button=action("",() -> {});
        Runnable render=() -> {
            boolean saved=token==null?prefs.contains(key):library.containsKey(id) && !library.get(id).optBoolean("removed");
            button.setText(saved?"✓  My List":"+  My List");
        };
        render.run();
        button.setOnClickListener(v -> {
            if (token!=null) {
                if (syncing) { toast("Sync in progress. Try again shortly."); return; }
                put(meta,!library.containsKey(id) || library.get(id).optBoolean("removed"),null,0,0,button);
                return;
            }
            if (prefs.contains(key)) prefs.edit().remove(key).apply();
            else try {
                JSONObject summary=new JSONObject(meta,new String[]{"type","id","name","poster"});
                prefs.edit().putString(key,summary.toString()).apply();
            } catch (Exception error) { toast("Unable to save this title"); }
            render.run();
            if (reloadLibrary!=null) reloadLibrary.run();
        });
        return button;
    }
    // Keep the text heading for black-on-transparent title art on our dark scrim.
    private static boolean visibleLogo(Bitmap image) {
        if(image==null) return false;
        int width=image.getWidth(), height=image.getHeight();
        int[] row=new int[width];
        int ink=0,bright=0;
        for(int y=0;y<height;y+=Math.max(1,height/60)) {
            image.getPixels(row,0,width,0,y,width,1);
            for(int color:row) {
                if(Color.alpha(color)<128) continue;
                ink++;
                if(Math.max(Color.red(color),Math.max(Color.green(color),Color.blue(color)))>=120) bright++;
            }
        }
        return ink>0 && bright*4>=ink;
    }

    private void loadTitleLogo(JSONObject item,ImageView logo,TextView fallback) {
        String asset=text(item,"logo");
        String id=Account.id(item);
        String url=asset.isEmpty() && id.matches("tt[0-9]+")?"https://images.metahub.space/logo/medium/"+id+"/img":asset;
        logo.setTag(url);
        if(!https(url)) return;
        art.execute(() -> {
            try {
                Bitmap result=image(url,500);
                if(!visibleLogo(result)) return;
                ui.post(() -> {
                    if(!url.equals(logo.getTag()) || result==null || isDestroyed()) return;
                    logo.setImageBitmap(result);
                    fallback.setVisibility(View.INVISIBLE);
                });
            } catch(Exception ignored) {}
        });
    }
    void details(JSONObject item) {
        String type=item.optString("type"), id=Account.id(item);
        String address=id.matches("tt[0-9]+")?BASE+"/meta/"+type+"/"+id+".json":null;
        for(int i=0;address==null && i<addons.length();i++) {
            JSONObject record=addons.optJSONObject(i);
            JSONObject manifest=record==null?null:record.optJSONObject("manifest");
            if(manifest!=null && Account.supports(manifest,"meta",type,id))
                address=Account.endpoint(record.optString("transportUrl"),"meta/"+type+"/"+Uri.encode(id,":"));
        }
        if (address==null || !type.matches("movie|series")) {
            toast("No matching title information."); return;
        }
        LinearLayout screen=stack(false);
        FrameLayout hero=new FrameLayout(this);
        int h=Math.max(190,getResources().getConfiguration().screenHeightDp*45/100);
        screen.addView(hero,MATCH,dp(h));
        PreviewBox preview=new PreviewBox(this,io,prefs,false);
        hero.addView(preview,new FrameLayout.LayoutParams(MATCH,MATCH));
        artwork(preview.art,text(item,"background"),1000);
        View tint=new View(this);
        tint.setBackground(new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT,new int[]{BG,0xe9000000,0x43000000,0x00000000}));
        hero.addView(tint,MATCH,MATCH);
        View edge=new View(this);
        edge.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{0,0,0,BG}));
        hero.addView(edge,MATCH,MATCH);
        LinearLayout info=stack(false);
        info.setGravity(Gravity.CENTER_VERTICAL);
        info.setPadding(dp(34),0,0,0);
        hero.addView(info,getResources().getDisplayMetrics().widthPixels/2,MATCH);
        LinearLayout nav=stack(true);
        TextView back=action("‹  Back",this::onBackPressed);
        append(nav,back);
        append(nav,sound(preview));
        append(info,nav);
        FrameLayout titleBlock=new FrameLayout(this);
        TextView name=label(item.optString("name"),28,WHITE,true);
        name.setMaxLines(2);
        name.setEllipsize(TextUtils.TruncateAt.END);
        titleBlock.addView(name,new FrameLayout.LayoutParams(MATCH,WRAP,Gravity.CENTER_VERTICAL));
        ImageView titleArt=new ImageView(this);
        titleArt.setScaleType(ImageView.ScaleType.FIT_START);
        titleBlock.addView(titleArt,dp(245),MATCH);
        info.addView(titleBlock,MATCH,dp(h>215?74:54));
        loadTitleLogo(item,titleArt,name);
        LinearLayout buttons=stack(true);
        append(info,horizontal(buttons));
        ScrollView lower=new ScrollView(this);
        lower.setSmoothScrollingEnabled(false);
        LinearLayout body=stack(false);
        body.setPadding(dp(34),dp(6),dp(34),dp(36));
        lower.addView(body);
        screen.addView(lower,new LinearLayout.LayoutParams(MATCH,0,1));
        boolean series="series".equals(type);
        JSONObject state=progress(library.get(id));
        String resume=state!=null && state.optInt("timeOffset")>0?state.optString("video_id"):"";
        // Mount the primary action before attaching the page. An immediate OK
        // waits for episode metadata without a later focus jump or a second press.
        boolean[] requested={false};
        TextView play=TVTheme.primary(this,"Play",() -> requested[0]=true);
        play.setId(View.generateViewId());
        back.setId(View.generateViewId());
        play.setNextFocusUpId(back.getId());
        back.setNextFocusDownId(play.getId());
        append(buttons,play);
        show(screen,true);
        if(!play.requestFocus()) play.requestFocusFromTouch();
        fetch(body,address,data -> {
            JSONObject meta=data.getJSONObject("meta");
            if (!id.equals(meta.optString("id")) || !type.equals(meta.optString("type"))) throw new IllegalArgumentException();
            metadata.put(id,meta);
            String video=series?Browsing.startEpisode(meta.optJSONArray("videos"),resume):id;
            TextView save=saveButton(meta);
            append(buttons,save);
            if(video.isEmpty()) {
                if(play.hasFocus()) save.requestFocus();
                buttons.removeView(play);
            } else {
                if(video.equals(resume)) play.setText("Resume");
                play.setOnClickListener(v -> streams(type,video,item.optString("name")));
            }
            TextView trailer=action("Trailer",() -> toast("No verified trailer available yet."));
            append(buttons,trailer);
            collections.buttons(buttons,meta);
            LinearLayout scores=stack(true);
            String score=text(meta,"imdbRating");
            if(id.matches("tt[0-9]+")) score(scores,score.isEmpty()?"IMDb":score,"https://www.imdb.com/title/"+id+"/",R.drawable.imdb);
            append(body,horizontal(scores));
            artwork(preview.art,text(meta,"background"),1000);
            preview.bind(meta,result -> {
                if (!result.trailer.isEmpty()) trailer.setOnClickListener(v -> play(result.trailer,null));
                if (!result.critics.isEmpty()) score(scores,result.critics,result.page,Integer.parseInt(result.critics.replace("%",""))>=60?R.drawable.critics:R.drawable.negative);
                if (!result.audience.isEmpty()) score(scores,result.audience,result.page,Integer.parseInt(result.audience.replace("%",""))>=60?R.drawable.audience:R.drawable.low_audience);
            });
            additionalScores(meta,item,scores);
            LinearLayout genres=stack(true);
            append(genres,label(date(meta)+"    "+text(meta,"runtime"),14,GRAY,false));
            JSONArray labels=meta.optJSONArray("genres");
            for(int i=0;labels!=null && i<labels.length();i++) {
                String tag=labels.optString(i);
                append(genres,navItem(tag,() -> openCatalog(CatalogCursor.top(type,"genre="+Uri.encode(tag)))));
            }
            append(body,horizontal(genres));
            String synopsis=text(meta,"description");
            if (!synopsis.isEmpty()) {
                TextView summary=action(synopsis,() -> {});
                summary.setMaxLines(2);
                summary.setTextSize(14);
                summary.setGravity(Gravity.START);
                summary.setTypeface(regular);
                summary.setBackground(null);
                summary.setPadding(dp(4),dp(4),dp(4),dp(4));
                summary.setOnFocusChangeListener((v,f) -> v.setBackground(f?TVTheme.rounded(this,0x25ffffff,8,true):null));
                summary.setEllipsize(TextUtils.TruncateAt.END);
                summary.setOnClickListener(v -> new Sheet.Builder(this).setTitle(item.optString("name"))
                        .setMessage(synopsis).setPositiveButton("Close",null).show());
                append(body,summary);
            }
            LinearLayout cast=stack(true);
            JSONArray names=meta.optJSONArray("cast");
            for (int i=0;names!=null && i<Math.min(8,names.length());i++) {
                String actor=names.optString(i);
                append(cast,action(actor,() -> searchFor(actor)));
            }
            extraDetails(meta,scores,cast,body);
            append(body,horizontal(cast));
            if (series) episodes(body,meta);
            JSONArray related=new JSONArray();
            String genre=meta.optJSONArray("genres")==null?"":meta.optJSONArray("genres").optString(0);
            for (JSONObject candidate:catalog) {
                if (!genre.isEmpty() && !id.equals(candidate.optString("id")) && titles(candidate,"genres").contains(genre)) related.put(candidate);
            }
            if (related.length()>0) {
                section(body,"More like this",() -> openCatalog(CatalogCursor.top(type,"genre="+Uri.encode(genre))));
                posters(body,related);
            }
            if(requested[0] && play.hasFocus() && screen()==screen && sheets.isEmpty()) play.performClick();
        });
    }
    private void searchFor(String query) {
        LinearLayout results=page(query);
        for (String type:new String[]{"movie","series"}) {
            LinearLayout row=stack(false);
            results.addView(row);
            section(row,type.equals("movie")?"Films":"Series",() -> openCatalog(CatalogCursor.top(type,"search="+Uri.encode(query))));
            fetch(row,BASE+"/catalog/"+type+"/top/search="+Uri.encode(query)+".json",data -> posters(row,data.getJSONArray("metas")));
        }
    }
    private void clips() {
        if (!prefs.getBoolean("reviews",true)) { toast("Enable trailers in Settings to watch Clips."); return; }

        FrameLayout screen=new FrameLayout(this);
        PreviewBox preview=new PreviewBox(this,io,prefs,true);
        screen.addView(preview,MATCH,MATCH);
        View gradient=new View(this);
        gradient.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP,new int[]{0xee000000,0x26000000,0,0x66000000}));
        screen.addView(gradient,MATCH,MATCH);
        LinearLayout header=stack(true);
        header.setPadding(dp(28),dp(15),0,0);
        append(header,action("‹  Back",this::onBackPressed));
        append(header,label("Clips",21,WHITE,true));
        screen.addView(header,MATCH,WRAP);
        LinearLayout footer=stack(false);
        footer.setPadding(dp(36),0,dp(36),dp(25));
        screen.addView(footer,new FrameLayout.LayoutParams(MATCH,WRAP,Gravity.BOTTOM));
        TextView title=label("Finding trailers…",24,WHITE,true);
        append(footer,title);
        LinearLayout row=stack(true);
        append(footer,horizontal(row));
        final class Feed implements Runnable {
            final ArrayDeque<CatalogCursor> pages=new ArrayDeque<>();
            final Set<String> examined=new HashSet<>(served);
            final ArrayDeque<JSONObject> queue=new ArrayDeque<>();
            final List<JSONObject> available=new ArrayList<>();
            final Map<String,Review> clips=new HashMap<>();
            final Set<String> urls=new HashSet<>();
            FilmSurface full;
            int cursor=-1,pending;
            boolean fetching,waiting=true;
            TextView next;
            Feed() {
                add(new JSONArray(catalog));
                pages.add(CatalogCursor.top("series",""));
                pages.add(CatalogCursor.top("movie",""));
                pages.addAll(CatalogCursor.installed(addons,true));
            }
            void add(JSONArray list) {
                List<JSONObject> batch=new ArrayList<>();
                for(int i=0;i<list.length();i++) {
                    JSONObject item=list.optJSONObject(i);
                    if(item!=null && item.optString("id").matches("tt[0-9]+") && examined.add(Account.id(item))) batch.add(item);
                }
                Collections.shuffle(batch,mix);
                queue.addAll(batch);
            }
            void display(int position) {
                if(position<0) return;
                if(position>=available.size()) { waiting=true;run();return; }
                cursor=position;
                waiting=false;
                JSONObject choice=available.get(cursor);
                served.add(Account.id(choice));
                title.setText(choice.optString("name")+"    ·    "+date(choice));
                Review media=clips.get(Account.id(choice));
                preview.playClip(media);
                if(full!=null && full==playing) {
                    full.engine.setMediaItem(androidx.media3.common.MediaItem.fromUri(media.trailer));
                    full.engine.prepare();
                    if(resumed) full.start();
                }
                run();
            }
            JSONObject current() { return cursor<0?null:available.get(cursor); }
            void advance() { display(cursor+1); }
            void fullscreen() {
                if(current()==null || waiting) return;
                play(clips.get(Account.id(current())).trailer,null);
                full=playing;
                if(full==null) return;
                full.clipFinished=() -> {
                    if(full!=playing) return;
                    if(prefs.getBoolean("repeatClip",false)) {
                        full.engine.seekTo(0);
                        full.start();
                    } else advance();
                };
            }
            void failed() {
                if(cursor>=0) available.remove(cursor--);
                advance();
            }
            public void run() {
                if((!screen.isAttachedToWindow() && (full==null || full!=playing)) || io.isShutdown()) return;
                if(waiting && cursor+1<available.size()) { advance();return; }
                boolean end=pending==0 && !fetching && queue.isEmpty() && pages.isEmpty() && cursor+1>=available.size();
                next.setText(end?"End of feed":waiting?"Finding clips…":"Next  ›");
                if(end) {
                    if(cursor<0) title.setText("No more playable clips this session.");
                    if(waiting && full!=null && full==playing) {
                        preview.playClip(null);
                        onBackPressed();
                    }
                    return;
                }
                if(available.size()-cursor>5) return;
                if(queue.isEmpty() && !fetching && !pages.isEmpty()) {
                    fetching=true;
                    CatalogCursor page=pages.remove();
                    io.execute(() -> {
                        try {
                            JSONArray fresh=page.accept(json(page.url()).getJSONArray("metas"));
                            ui.post(() -> {
                                fetching=false;
                                if(!page.exhausted) pages.add(page);
                                add(fresh);run();
                            });
                        } catch(Exception failed) { ui.post(() -> { fetching=false;run(); }); }
                    });
                }
                while(pending<2 && !queue.isEmpty()) {
                    pending++;
                    JSONObject choice=queue.remove();
                    io.execute(() -> {
                        Review result=null;
                        try { result=review(choice); } catch(Exception ignored) {}
                        Review media=result;
                        ui.post(() -> {
                            pending--;
                            if(media!=null && https(media.trailer) && urls.add(media.trailer)) {
                                clips.put(Account.id(choice),media);
                                available.add(choice);
                            }
                            run();
                        });
                    });
                }
            }
        }
        Feed feed=new Feed();
        feed.next=action("Next  ›",feed::advance);
        preview.unavailable=feed::failed;
        preview.completed=feed::advance;
        append(row,action("‹  Previous",() -> feed.display(feed.cursor-1)));
        append(row,feed.next);
        append(row,action("−10s",() -> preview.seek(-10000)));
        append(row,action("Play / Pause",preview::togglePause));
        append(row,action("+10s",() -> preview.seek(10000)));
        append(row,sound(preview));
        append(row,action("Details",() -> { if(feed.current()!=null) details(feed.current()); }));
        append(row,action("Full screen",feed::fullscreen));
        show(screen,true);
        feed.next.requestFocus();
        screen.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            public void onViewAttachedToWindow(View v) { feed.full=null;feed.run(); }
            public void onViewDetachedFromWindow(View v) {}
        });
        feed.run();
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
            episodeParents.put(text(ep,"id"),Account.id(meta));
        }
        if (seasons.isEmpty()) { append(body,label("No episodes listed.",16,GRAY,false)); return; }
        String previous=null;
        for (int season:seasons.keySet()) if (season>0) {
            for (JSONObject ep:seasons.get(season).values()) {
                if (previous!=null) nextVideos.put(previous,ep.optString("id"));
                previous=ep.optString("id");
            }
        }
        LinearLayout tabs = stack(true);
        LinearLayout list = stack(false);
        append(body,horizontal(tabs));
        body.addView(list);
        Integer first = seasons.ceilingKey(1);
        if (first == null) first = seasons.firstKey();
        JSONObject last=progress(library.get(Account.id(meta)));
        if(last!=null) {
            String[] parts=last.optString("video_id").split(":");
            if (parts.length==3) try {
                int recent=Integer.parseInt(parts[1]);
                if (seasons.containsKey(recent)) first=recent;
            } catch (NumberFormatException ignored) {}
        }
        append(tabs,action("Find episode",() -> {
            LinearLayout search=page("Find episode");
            Field box=new Field(this);
            box.setSingleLine(true);
            box.setHint("Title, air date or S02E03");
            append(search,box);
            LinearLayout results=stack(false);
            Runnable find=() -> {
                String query=box.getText().toString().trim();
                List<JSONObject> matches=new ArrayList<>();
                for(TreeMap<Integer,JSONObject> group:seasons.values())
                    for(JSONObject ep:group.values()) if (Browsing.matchesEpisode(ep,query)) matches.add(ep);
                results.removeAllViews();
                append(results,label(matches.size()+" episodes",16,GRAY,true));
                episodePage(results,matches,0);
            };
            append(search,action("Search episodes",find));
            search.addView(results);
            box.setOnEditorActionListener((v,k,e) -> { find.run(); return true; });
            box.requestFocus();
        }));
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
            String name = "S"+episode.optInt("season")+" E"+episode.optInt("episode",episode.optInt("number"))+"    "+
                episode.optString("title",episode.optString("name","Episode"));
            String id=episode.optString("id");
            boolean hide=prefs.getBoolean("spoilers",false);
            LinearLayout tile=stack(true);
            tile.setFocusable(true);
            tile.setOnClickListener(v -> streams("series",id,name));
            tile.setBackground(TVTheme.rounded(this,TVTheme.SURFACE,8,false));
            tile.setOnFocusChangeListener((v,f) -> v.setBackground(TVTheme.rounded(this,f?0xff321419:TVTheme.SURFACE,8,f)));
            tile.setPadding(dp(9),dp(9),dp(14),dp(9));
            String thumbnail=text(episode,"thumbnail");
            JSONObject state=progress(library.get(episodeParents.get(id)));
            float fraction=state!=null && id.equals(state.optString("video_id"))?progressFraction(state):0;
            if(!hide && https(thumbnail)) tile.addView(new TileArtwork(this,thumbnail,fraction),dp(148),dp(83));
            LinearLayout lines=stack(false);
            lines.setPadding(dp(12),0,0,0);
            LinearLayout heading=stack(true);
            TextView caption=label(name,15,WHITE,true);
            caption.setMaxLines(2);
            caption.setEllipsize(TextUtils.TruncateAt.END);
            heading.addView(caption,new LinearLayout.LayoutParams(0,WRAP,1));
            heading.addView(label(date(episode),13,GRAY,false));
            lines.addView(heading);
            String overview=text(episode,"overview");
            if(!hide && !overview.isEmpty()) {
                TextView summary=label(overview,14,GRAY,false);
                summary.setMaxLines(3);
                summary.setEllipsize(TextUtils.TruncateAt.END);
                summary.setPadding(0,dp(4),0,0);
                lines.addView(summary);
            }
            tile.addView(lines,new LinearLayout.LayoutParams(0,WRAP,1));
            TextView mark=label("",13,WHITE,true);
            tile.addView(mark);
            tile.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
                public void onViewAttachedToWindow(View v) {
                    mark.setText(prefs.getBoolean("seen/"+id,false)?"   ✓  Watched":"");
                }
                public void onViewDetachedFromWindow(View v) {}
            });
            append(list,tile);
        }
        if (entries.size() > start + 30) append(list,action("More episodes",() -> {
            int index = list.getChildCount()-1;
            list.removeViewAt(index);
            episodePage(list,entries,start+30);
            list.getChildAt(index).requestFocus();
        }));
    }

    private static final class StreamChoice {
        final String title;
        final JSONObject entry;
        StreamChoice(String title,JSONObject entry) { this.title=title;this.entry=entry; }
    }
    private List<StreamChoice> choices=Collections.emptyList();
    private String resumeKey="";
    private int retainedPosition;
    private JSONObject activeHints;
    void chooseSoundtrack(FilmSurface film) {
        if(film!=playing || positionKey==null || positionKey.startsWith("offline/")) return;
        TrackPanel.Menu menu=controls.tracks.new Menu();
        if(film.alternateAudio()) menu.add("Restore original stream audio",() -> film.audioSource(null));
        Set<String> urls=new HashSet<>();
        urls.add(film.uri.toString());
        for(StreamChoice choice:choices) {
            String link=choice.entry.optString("url");
            if(!https(link) || !urls.add(link)) continue;
            menu.add(choice.title,() -> new Sheet.Builder(this).setTitle("Use only the audio from this stream?")
                .setMessage("The current picture and position stay selected. Use the same cut of the title. Two streams may double data use and count against provider limits.")
                .setPositiveButton("Use audio",(d,i) -> { if(film==playing) film.audioSource(Uri.parse(link)); })
                .setNegativeButton("Cancel",null).show());
        }
        if(menu.actions.isEmpty()) { toast("No other direct streams for this title.");return; }
        menu.show("Audio from another stream");
    }
    void changeSource() {
        if(playing==null || positionKey==null || choices.isEmpty()) { onBackPressed();return; }
        TrackPanel.Menu menu=controls.tracks.new Menu();
        for(StreamChoice choice:choices) {
            JSONObject item=choice.entry;
            String link=item.optString("url");
            boolean current=link.equals(playing.uri.toString());
            menu.add((current?"✓   ":"")+choice.title,() -> {
                if(current) return;
                int at=playing.getCurrentPosition();
                boolean start=playing.engine.getPlayWhenReady();
                String key=positionKey;
                int sleep=controls.sleepEpisodes;
                long deadline=controls.sleepAt;
                positionKey=null;
                onBackPressed();
                resumeAt=at;
                inline=item.optJSONArray("subtitles");
                activeHints=item.optJSONObject("behaviorHints");
                hash=item.optString("infoHash");
                play(link,key);
                if(controls!=null) {
                    controls.sleepEpisodes=sleep;
                    controls.sleepAt=deadline;
                    if(!start) playing.pause();
                }
            });
        }
        menu.add("Return to sources",this::onBackPressed);
        menu.show("Switch stream");
    }
    private void streams(String type, String id, String name) {
        List<StreamChoice> offered=new ArrayList<>();
        LinkedHashMap<String,String> sources=new LinkedHashMap<>();
        String resource="stream/"+type+"/"+Uri.encode(id,":");
        if (token!=null) {
            for (int i=0;i<addons.length();i++) {
                JSONObject entry=addons.optJSONObject(i);
                JSONObject manifest=entry==null?null:entry.optJSONObject("manifest");
                if (manifest==null || !Account.streams(manifest,type,id)) continue;
                String endpoint=Account.endpoint(entry.optString("transportUrl"),resource);
                if (endpoint!=null) sources.put(endpoint,manifest.optString("name","Add-on"));
            }
        } else if (guestManifest!=null) {
            String url=Account.endpoint(guestManifest,resource);
            if (url!=null) sources.put(url,prefs.getString("provider","Source"));
        }
        LinearLayout body=page(name);
        View initialFocus=root.findFocus();
        if (sources.isEmpty()) {
            if (token==null) {
                append(body,action("Sign in to Stremio",this::account));
                append(body,action("Add a source manually",() -> entry(true)));
            } else {
                append(body,label(syncing?"Syncing add-ons…":"No installed stream add-on supports this title.",16,GRAY,false));
                append(body,action("Retry",() -> { onBackPressed(); streams(type,id,name); }));
                append(body,action("Account and add-ons",this::account));
            }
            return;
        }
        String key="position/"+type+"/"+id;
        String parent=episodeParents.containsKey(id)?episodeParents.get(id):metadata.containsKey(id)?id:id.split(":")[0];
        JSONObject state=progress(library.get(parent));
        int resume=token==null ? prefs.getInt(key,0) :
                state!=null && id.equals(state.optString("video_id",parent)) ? state.optInt("timeOffset") : 0;
        boolean[] restart={false};
        if (resume>0) {
            TextView start=action("Resume at "+(resume/60000)+" min   ·   Start over",() -> {});
            start.setOnClickListener(v -> {
                restart[0]=!restart[0];
                start.setText(restart[0]?"From beginning   ·   Resume instead":"Resume at "+(resume/60000)+" min   ·   Start over");
            });
            append(body,start);
        }
        for(Map.Entry<String,String> provider:sources.entrySet()) {
            LinearLayout host=stack(false);
            append(body,label(provider.getValue(),18,WHITE,true));
            body.addView(host);
            fetch(host,provider.getKey(),data -> {
                JSONArray options=data.getJSONArray("streams");
                int matches=0;
                for (JSONObject source:Browsing.ranked(options,prefs.getBoolean("smart",true))) {
                    if (!https(text(source,"url"))) continue;
                    String url=source.optString("url");
                    String description=source.optString("title",source.optString("description",""));
                    String caption=source.optString("name","Stream")+"   "+description;
                    if (caption.contains("://")) caption="Stream "+(matches+1);
                    if (caption.length()>160) caption=caption.substring(0,160);
                    offered.add(new StreamChoice(provider.getValue()+"    ·    "+caption,source));
                    LinearLayout streamRow=stack(true);
                    TextView title=action(caption,() -> {
                        if (prefs.getBoolean("external",false)) {
                            try {
                                startActivity(new android.content.Intent(android.content.Intent.ACTION_VIEW)
                                        .setDataAndType(Uri.parse(url),"video/*"));
                                return;
                            } catch (Exception missing) { toast("No external player. Using Stremio."); }
                        }
                        currentTitle=metadata.get(parent);
                        currentVideo=id;
                        inline=source.optJSONArray("subtitles");
                        activeHints=source.optJSONObject("behaviorHints");
                        hash=source.optString("infoHash");
                        choices=offered;
                        resumeAt=restart[0]?0:key.equals(resumeKey)?retainedPosition:resume;
                        restart[0]=false;
                        resumeKey="";
                        play(url,key);
                    });
                    title.setMaxLines(4);
                    title.setEllipsize(TextUtils.TruncateAt.END);
                    title.setGravity(Gravity.START|Gravity.CENTER_VERTICAL);
                    streamRow.addView(title,new LinearLayout.LayoutParams(0,WRAP,1));
                    append(streamRow,action("Download",() -> downloads.offer(url,metadata.get(parent),id,name)));
                    append(host,streamRow);
                    // The first playable response wins. Never take focus back from the viewer.
                    if(offered.size()==1 && initialFocus!=null && initialFocus.hasFocus()
                            && body.isAttachedToWindow() && sheets.isEmpty()) title.requestFocus();
                    matches++;
                }
                if (matches==0) append(host,label("No direct HTTPS streams from this add-on.",15,GRAY,false));
            });
        }
    }
    private final Map<String,String> originalLanguages=new HashMap<>();
    private TVPlayback.Segment skip;
    private void cueSkips(FilmSurface video,FrameLayout host) {
        skip=null;
        if (!prefs.getBoolean("segments",true)) return;
        int duration=video.getDuration();
        String url=TVPlayback.lookup(currentVideo,duration);
        if (url==null) return;
        io.execute(() -> {
            try {
                List<TVPlayback.Segment> segments=TVPlayback.segments(json(url),duration);
                if (segments.isEmpty()) return;
                ui.post(() -> {
                    if (playing!=video || isDestroyed()) return;
                    TextView label=label("",15,BG,true);
                    label.setPadding(dp(15),dp(10),dp(15),dp(10));
                    label.setBackground(panel(WHITE,false));
                    label.setOnClickListener(v -> { if(skip!=null) {video.seek(skip.end,true);skip=null;} });
                    FrameLayout.LayoutParams params=new FrameLayout.LayoutParams(WRAP,WRAP,Gravity.END|Gravity.BOTTOM);
                    params.setMargins(0,0,dp(40),dp(132));
                    label.setVisibility(View.GONE);
                    label.setFocusable(false);
                    host.addView(label,params);
                    ui.post(new Runnable() {
                        public void run() {
                            if (playing!=video || isDestroyed()) return;
                            int position=video.getCurrentPosition();
                            TVPlayback.Segment previous=skip;
                            skip=null;
                            for (TVPlayback.Segment part:segments) if (part.contains(position)) {
                                skip=part;
                                if (part.opening() && prefs.getBoolean("autoskip",false) && video.isPlaying()) {
                                    video.seek(part.end,true);
                                    segments.remove(part);
                                    skip=null;
                                }
                                break;
                            }
                            if(previous!=skip || (skip==null && label.getVisibility()==View.VISIBLE)) {
                                label.setVisibility(skip==null?View.GONE:View.VISIBLE);
                                if (skip!=null) label.setText("OK    Skip "+skip.name);
                            }
                            ui.postDelayed(this,350);
                        }
                    });
                });
            } catch (Exception ignored) {}
        });
    }
    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        if (!sheets.isEmpty()) return sheets.getLast().navigate(event) || super.dispatchKeyEvent(event);
        int key=event.getKeyCode();
        if (playing!=null && skip!=null && !controls.isShown() && event.getAction()==KeyEvent.ACTION_DOWN && event.getRepeatCount()==0
                && (key==KeyEvent.KEYCODE_DPAD_CENTER || key==KeyEvent.KEYCODE_ENTER)) {
            playing.seek(skip.end,true);
            skip=null;
            return true;
        }
        if (playing!=null && controls!=null && controls.handle(event)) return true;
        return super.dispatchKeyEvent(event);
    }
    private void ratingKeys() {
        LinearLayout body=page("Connect ratings services");
        append(body,label("Optional services receive your key and the IMDb ID when you open Details. Keys stay on this TV until removed or you sign out.",15,GRAY,false));
        if (android.os.Build.VERSION.SDK_INT<23) {
            append(body,label("Saving keys requires Android 6 or newer.",16,GRAY,false));
            return;
        }
        for (SessionStore store:new SessionStore[]{SessionStore.MDB,SessionStore.OMDB}) {
            String name=store==SessionStore.MDB?"MDBList":"OMDb";
            TextView status=label(name+(store.load(prefs)==null?"":"    ·    Key saved"),17,WHITE,true);
            append(body,status);
            Field input=new Field(this);
            input.setHint(name+" API key");
            input.setSingleLine(true);
            input.setSaveEnabled(false);
            input.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
            append(body,input);
            LinearLayout controls=stack(true);
            append(controls,action("Save key",() -> {
                String key=input.getText().toString().trim();
                if (!key.matches("[A-Za-z0-9_-]{4,160}")) { toast("Check the API key."); return; }
                input.setText("");
                status.setText(name+(store.save(prefs,key)?"    ·    Key saved":"    ·    Unable to secure key"));
            }));
            append(controls,action("Remove key",() -> {
                input.setText("");
                store.clear(prefs);
                status.setText(name);
            }));
            append(body,controls);
        }
    }
    private void additionalScores(JSONObject meta,JSONObject item,LinearLayout row) {
        String id=meta.optString("id"), type=meta.optString("type");
        String query=Uri.encode(meta.optString("name"));
        long movie=meta.optLong("moviedb_id",item.optLong("moviedb_id",0));
        String tmdb="https://www.themoviedb.org/"+(type.equals("series")?"tv/":"movie/")+movie;
        Set<String> seen=new HashSet<>();
        class Marks {
            void show(Map<String,String> values) {
                if (!row.isAttachedToWindow() || isDestroyed()) return;
                for (Map.Entry<String,String> entry:values.entrySet()) {
                    String service=entry.getKey(), value=entry.getValue();
                    if (value.isEmpty() || !seen.add(service)) continue;
                    switch (service) {
                        case "trakt": score(row,value,"https://trakt.tv/search?query="+query,R.drawable.trakt); break;
                        case "tmdb": score(row,value,movie>0?tmdb:"https://www.themoviedb.org/search?query="+query,R.drawable.tmdb); break;
                        case "letterboxd": score(row,value,"https://letterboxd.com/search/"+query+"/",R.drawable.letterboxd); break;
                        case "metacritic": score(row,value,"https://www.metacritic.com/search/"+query+"/",R.drawable.metacritic); break;
                        case "ebert": score(row,value,"https://www.rogerebert.com/search?q="+query,R.drawable.ebert); break;
                        case "myanimelist": score(row,value,"https://myanimelist.net/anime.php?q="+query,R.drawable.anime); break;
                    }
                }
            }
        }
        Marks marks=new Marks();
        marks.show(TitleScores.parse(item,id,type,"addon"));
        marks.show(TitleScores.parse(meta,id,type,"addon"));
        if (movie>0 && prefs.getBoolean("tmdb",true) && !seen.contains("tmdb")) io.execute(() -> {
            try {
                String rating=TitleScores.tmdb(ratingResponse(tmdb));
                ui.post(() -> marks.show(Collections.singletonMap("tmdb",rating)));
            } catch (Exception ignored) {}
        });
        for (SessionStore store:new SessionStore[]{SessionStore.MDB,SessionStore.OMDB}) {
            String key=store.load(prefs);
            if (key==null) continue;
            boolean mdb=store==SessionStore.MDB;
            String path=mdb?"https://api.mdblist.com/imdb/"+(type.equals("series")?"show/":"movie/")+id+"?apikey="
                    :"https://www.omdbapi.com/?i="+id+"&apikey=";
            io.execute(() -> {
                try {
                    JSONObject result=new JSONObject(ratingResponse(path+Uri.encode(key)));
                    Map<String,String> ratings=TitleScores.parse(result,id,type,mdb?"mdb":"omdb");
                    ui.post(() -> marks.show(ratings));
                } catch (Exception ignored) {}
            });
        }
    }
    private void extraDetails(JSONObject meta,LinearLayout scores,LinearLayout cast,LinearLayout body) {
        String id=meta.optString("id"), type=meta.optString("type");
        String language=text(meta,"original_language");
        if (language.isEmpty()) language=text(meta,"language");
        if (!language.isEmpty()) originalLanguages.put(id,language);
        String extra=TextUtils.join("    ·    ",nonempty(language,text(meta,"country"),text(meta,"status"),text(meta,"awards")));
        if (!extra.isEmpty()) append(body,label(extra,14,GRAY,false));
        if (!prefs.getBoolean("metadata",true)) return;
        if (type.equals("series")) io.execute(() -> {
            try {
                JSONObject show=json("https://api.tvmaze.com/lookup/shows?imdb="+id);
                if (!id.equals(show.getJSONObject("externals").optString("imdb"))) return;
                String original=text(show,"language");
                String url=text(show,"url");
                double rating=show.getJSONObject("rating").optDouble("average");
                ui.post(() -> {
                    if (isDestroyed() || !scores.isAttachedToWindow()) return;
                    if (!original.isEmpty() && !originalLanguages.containsKey(id)) originalLanguages.put(id,original);
                    if (url.startsWith("https://www.tvmaze.com/shows/") && rating>0 && rating<=10)
                        score(scores,String.valueOf(rating),url,R.drawable.tvmaze);
                });
            } catch(Exception ignored) {}
        });
        io.execute(() -> {
            try {
                JSONObject credits=json("https://cinemeta-live.strem.io/meta/"+type+"/"+id+".json").getJSONObject("meta");
                if (!id.equals(credits.optString("id")) || !type.equals(credits.optString("type"))) return;
                JSONArray names=credits.getJSONArray("credits_cast");
                ui.post(() -> {
                    if (isDestroyed() || !cast.isAttachedToWindow() || cast.hasFocus() || names.length()==0) return;
                    cast.removeAllViews();
                    for (int i=0;i<Math.min(12,names.length());i++) {
                        JSONObject entry=names.optJSONObject(i);
                        if (entry==null || text(entry,"name").isEmpty()) continue;
                        String person=text(entry,"name");
                        LinearLayout tile=stack(false);
                        tile.setGravity(Gravity.CENTER_HORIZONTAL);
                        tile.setPadding(dp(5),dp(6),dp(5),dp(6));
                        tile.setFocusable(true);
                        tile.setOnFocusChangeListener((v,focus) -> v.setBackground(panel(focus?0xff222226:BG,focus)));
                        tile.setOnClickListener(v -> searchFor(person));
                        String path=text(entry,"profile_path");
                        if (path.matches("/[A-Za-z0-9_-]{1,110}\\.jpg")) {
                            ImageView photo=new ImageView(this);
                            photo.setScaleType(ImageView.ScaleType.CENTER_CROP);
                            GradientDrawable circle=new GradientDrawable();
                            circle.setShape(GradientDrawable.OVAL);
                            circle.setColor(0xff222222);
                            photo.setBackground(circle);
                            photo.setClipToOutline(true);
                            tile.addView(photo,dp(60),dp(60));
                            artwork(photo,"https://image.tmdb.org/t/p/w185"+path,185);
                        }
                        for (String value:new String[]{person,text(entry,"character")}) {
                            TextView caption=label(value,12,person.equals(value)?WHITE:GRAY,person.equals(value));
                            caption.setSingleLine(true);
                            caption.setGravity(Gravity.CENTER);
                            caption.setEllipsize(TextUtils.TruncateAt.END);
                            tile.addView(caption,dp(108),dp(18));
                        }
                        append(cast,tile);
                    }
                });
            } catch (Exception ignored) {}
        });
    }
    private static List<String> nonempty(String... values) {
        List<String> items=new ArrayList<>();
        for (String value:values) if (!value.isEmpty() && !"N/A".equals(value)) items.add(value);
        return items;
    }
    private int resumeAt;
    String hash="";
    private JSONArray inline;
    private String followingSleep;
    boolean hasEpisodes() { return positionKey!=null && !positionKey.startsWith("offline/") && currentTitle!=null && currentTitle.optJSONArray("videos")!=null; }
    void downloadVideo(String link) { downloads.offer(link,currentTitle,currentVideo,currentTitle==null?"Video":currentTitle.optString("name")); }
    void episodeMenu() {
        if(!hasEpisodes()) return;
        TreeMap<Integer,List<JSONObject>> seasons=new TreeMap<>();
        JSONArray videos=currentTitle.optJSONArray("videos");
        for(int i=0;i<videos.length();i++) {
            JSONObject ep=videos.optJSONObject(i);
            if(ep==null || text(ep,"id").isEmpty() || !ep.has("season")) continue;
            int n=ep.optInt("season");
            if(!seasons.containsKey(n)) seasons.put(n,new ArrayList<>());
            seasons.get(n).add(ep);
        }
        TrackPanel.Menu menu=controls.tracks.new Menu();
        for(int season:seasons.keySet()) menu.add("Season "+season,() -> seasonMenu(seasons,season));
        menu.show("Episodes");
    }
    private void seasonMenu(TreeMap<Integer,List<JSONObject>> seasons,int season) {
        TrackPanel.Menu menu=controls.tracks.new Menu();
        Integer before=seasons.lowerKey(season),after=seasons.higherKey(season);
        if(before!=null) menu.add("‹   Season "+before,() -> seasonMenu(seasons,before));
        if(after!=null) menu.add("Season "+after+"   ›",() -> seasonMenu(seasons,after));
        menu.add("Mark season watched on this TV",() -> {
            SharedPreferences.Editor edit=prefs.edit();
            for(JSONObject ep:seasons.get(season)) edit.putBoolean("seen/"+text(ep,"id"),true);
            edit.apply();
            seasonMenu(seasons,season);
        });
        for(JSONObject ep:seasons.get(season)) {
            String id=text(ep,"id");
            String name=ep.optInt("episode",ep.optInt("number"))+".   "+ep.optString("title",ep.optString("name","Episode"));
            boolean watched=prefs.getBoolean("seen/"+id,false);
            menu.add((watched?"✓    ":"")+(id.equals(currentVideo)?"Playing   ·   ":"")+name,() -> {
                TrackPanel.Menu item=controls.tracks.new Menu();
                item.add("Play episode",() -> switchEpisode(id));
                item.add(watched?"Mark unwatched":"Mark watched",() -> {
                    prefs.edit().putBoolean("seen/"+id,!watched).apply();
                    seasonMenu(seasons,season);
                });
                item.show(name);
            });
        }
        menu.show("Season "+season);
    }
    private void switchEpisode(String id) {
        if(controls!=null && controls.sleepEpisodes==2) followingSleep=id;
        onBackPressed();
        onBackPressed();
        streams("series",id,"Choose stream");
    }
    private Map<String,String> subtitleSources(String suffix) {
        Map<String,String> providers=new LinkedHashMap<>();
        if(currentTitle==null || currentVideo==null) return providers;
        String type=currentTitle.optString("type");
        String resource="subtitles/"+type+"/"+Uri.encode(currentVideo,":")+suffix;
        for(int i=0;i<addons.length();i++) {
            JSONObject record=addons.optJSONObject(i);
            JSONObject manifest=record==null?null:record.optJSONObject("manifest");
            if(manifest==null || !Account.supports(manifest,"subtitles",type,currentVideo)) continue;
            String url=Account.endpoint(record.optString("transportUrl"),resource);
            if(url!=null) providers.put(url,manifest.optString("name","Add-on"));
        }
        if(token==null && guestManifest!=null) {
            String url=Account.endpoint(guestManifest,resource);
            if(url!=null) providers.put(url,"Source");
        }
        return providers;
    }
    private void play(String url, String key) {
        if (!https(url)) return;
        playMedia(Uri.parse(url),key);
    }
    void playOffline(JSONObject title,java.io.File file) {
        currentTitle=title;
        currentVideo=title.optString("video");
        String key="offline/"+currentVideo;
        resumeAt=prefs.getInt(key,0);
        playMedia(Uri.fromFile(file),key);
    }
    void restartWithFilter(int mode) {
        FilmSurface previous=playing;
        Uri uri=previous.uri;
        String key=positionKey;
        int at=previous.getCurrentPosition();
        boolean run=previous.engine.getPlayWhenReady();
        int old=prefs.getInt("filter",0);
        prefs.edit().putInt("filter",mode).apply();
        positionKey=null;
        onBackPressed();
        resumeAt=at;
        playMedia(uri,key);
        if(!run) playing.pause();
        if(!prefs.getBoolean("remember",true)) prefs.edit().putInt("filter",old).apply();
    }
    private void playMedia(Uri uri,String key) {
        boolean offline=key!=null && key.startsWith("offline/");
        positionKey = key;
        FrameLayout page = new FrameLayout(this);
        page.setBackgroundColor(Color.BLACK);
        String language=currentTitle==null?null:originalLanguages.get(Account.id(currentTitle));
        FilmSurface video=new FilmSurface(this,prefs,uri,key==null,language==null?"":TVPlayback.language(language));
        playing=video;
        page.addView(video,MATCH,MATCH);
        TextView wait=label("Buffering…",16,WHITE,true);
        wait.setBackground(panel(0xa0000000,false));
        wait.setPadding(dp(20),dp(10),dp(20),dp(10));
        page.addView(wait,new FrameLayout.LayoutParams(WRAP,WRAP,Gravity.CENTER));
        show(page,true);
        String next=key==null || offline?null:nextVideos.get(currentVideo);
        String title=key==null?"Trailer":currentTitle==null?"Now playing":currentTitle.optString("name");
        if(key!=null && currentVideo!=null) {
            String[] parts=currentVideo.split(":");
            if(parts.length==3) title+="    ·    S"+parts[1]+" E"+parts[2];
        }
        TVControls overlay=new TVControls(this,prefs,video,title,key==null,next==null?null:() -> switchEpisode(next));
        controls=overlay;
        if(key!=null && followingSleep!=null && followingSleep.equals(currentVideo)) {
            controls.sleepEpisodes=1;
            followingSleep=null;
        }
        page.addView(overlay,MATCH,MATCH);
        if(key!=null && !offline) {
            overlay.tracks.hints=Captions.extras(activeHints);
            overlay.tracks.search(inline,subtitleSources(""));
        }
        if(key!=null) video.missingVideo=() -> {
            if(playing!=video) return;
            new Sheet.Builder(this).setTitle("Sound but no picture")
                .setMessage("This decoder hasn’t produced a frame. Try another video stream or retry with the device decoder.")
                .setPositiveButton("Retry",(d,i) -> { video.mode(2);video.start(); })
                .setNeutralButton(offline?null:"Sources",(d,i) -> changeSource())
                .setNegativeButton("Back",(d,i) -> onBackPressed()).show();
        };
        video.engine.addListener(new androidx.media3.common.Player.Listener() {
            @Override public void onPlaybackStateChanged(int state) {
                if(playing!=video || video.released) return;
                wait.setVisibility(state==androidx.media3.common.Player.STATE_BUFFERING?View.VISIBLE:View.GONE);
                if(state==androidx.media3.common.Player.STATE_READY && !video.ready) {
                    video.ready=true;
                    if(key!=null && !offline) cueSkips(video,page);
                    overlay.tracks.restore();
                    overlay.ready();
                }
                if(state!=androidx.media3.common.Player.STATE_ENDED) return;
                if(video.clipFinished!=null) { video.clipFinished.run();return; }
                while(!sheets.isEmpty()) sheets.getLast().dismiss();
                if(positionKey!=null) {
                    resumeKey="";
                    prefs.edit().putBoolean("seen/"+currentVideo,true).apply();
                    if(offline || token==null) prefs.edit().remove(positionKey).apply();
                    else if(currentTitle!=null) put(currentTitle,null,currentVideo,0,video.getDuration(),null);
                }
                positionKey=null;
                if(next!=null && overlay.shouldAdvance()) switchEpisode(next);
                else onBackPressed();
            }
            @Override public void onRenderedFirstFrame() {
                android.util.Log.i("StremioTransport","First video frame");
            }
            @Override public void onPlayerError(androidx.media3.common.PlaybackException error) {
                if(playing!=video || video.released) return;
                android.util.Log.w("StremioTransport",error.getErrorCodeName());
                if(video.alternateAudio()) {
                    video.restoreAudio();
                    return;
                }
                if(error.errorCode>=4000 && error.errorCode<5000 && video.retryBaseLayer()) return;
                if(video.filter>0) {
                    ui.post(() -> {
                        if(playing!=video) return;
                        while(!sheets.isEmpty()) sheets.getLast().dismiss();
                        restartWithFilter(0);
                        toast("Retrying with direct output.");
                    });
                    return;
                }
                wait.setVisibility(View.GONE);
                new Sheet.Builder(MainActivity.this).setTitle("Playback unavailable")
                    .setMessage("Try this stream again or choose another source.")
                    .setPositiveButton("Retry",(d,i) -> { video.engine.prepare();video.start(); })
                    .setNeutralButton(key==null || offline?null:"Sources",(d,i) -> changeSource())
                    .setNegativeButton("Back",(d,i) -> onBackPressed()).show();
            }
        });
        video.requestFocus();
        video.open(key==null?0:resumeAt);
        if(resumed) video.start();
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    private void remember() {
        if (playing == null || positionKey == null) return;
        int milliseconds = playing.getCurrentPosition();
        if(milliseconds>0 && playing.getDuration()>milliseconds && !positionKey.startsWith("offline/")) {
            resumeKey=positionKey;
            retainedPosition=milliseconds;
        }
        if (token!=null && !positionKey.startsWith("offline/")) {
            if (currentTitle!=null && milliseconds>0 && playing.getDuration()>milliseconds)
                put(currentTitle,null,currentVideo,milliseconds,playing.getDuration(),null);
            return;
        }
        if (milliseconds > 0 && playing.getDuration()>milliseconds+5000)
            prefs.edit().putInt(positionKey,milliseconds).apply();
    }
    private TextView notice;
    void toast(String message) {
        if (isDestroyed()) return;
        if (notice!=null) root.removeView(notice);
        TextView label=label(message,15,WHITE,true);
        notice=label;
        label.setBackground(panel(0xf029292f,false));
        label.setPadding(dp(20),dp(12),dp(20),dp(12));
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(WRAP,WRAP,Gravity.CENTER_HORIZONTAL|Gravity.BOTTOM);
        p.bottomMargin=dp(108);
        root.addView(label,p);
        ui.postDelayed(() -> root.removeView(label),3200);
    }
    @Override public void onBackPressed() {
        if (!sheets.isEmpty()) { sheets.getLast().dismiss(); return; }
        if (playing != null) {
            remember();
            playing.stopPlayback();
            playing = null;
            controls=null;
            skip=null;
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
        if(playing!=null && !(android.os.Build.VERSION.SDK_INT>=24 && isInPictureInPictureMode())) {
            resumeVideo=playing.engine.getPlayWhenReady();
            controls.bar.cancel();
            playing.pause();
        }
        super.onPause();
    }
    private boolean resumeVideo;
    @Override protected void onResume() {
        super.onResume();
        resumed = true;
        if(resumeVideo && playing!=null) playing.start();
        resumeVideo=false;
    }
    @Override protected void onDestroy() {
        if (playing != null) { playing.stopPlayback();playing=null; }
        if(downloads!=null) downloads.cancel();
        accountIO.shutdown();
        io.shutdownNow();
        art.shutdownNow();
        ui.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
