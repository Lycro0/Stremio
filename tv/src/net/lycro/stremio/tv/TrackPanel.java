package net.lycro.stremio.tv;

import android.content.SharedPreferences;
import androidx.media3.common.*;
import org.json.*;
import java.util.*;
import java.io.*;

/** A menu is always scoped to its player and to a concrete track group, never a transient index. */
final class TrackPanel {
    final MainActivity app;
    final FilmSurface video;
    final SharedPreferences prefs;
    private final Map<String,String> sidecars=new LinkedHashMap<>();
    String hints="";
    private int requests;
    private boolean manual;
    private final byte[][] saved=new byte[2][];
    TrackPanel(MainActivity owner,FilmSurface surface,SharedPreferences settings) {
        app=owner;
        video=surface;
        prefs=settings;
    }
    boolean remember() { return prefs.getBoolean("remember",true); }
    void search(JSONArray inline,Map<String,String> providers) {
        collect(inline,"Stream");
        for(Map.Entry<String,String> provider:providers.entrySet()) {
            requests++;
            app.io.execute(() -> {
                JSONArray entries=null;
                if(!hints.isEmpty()) {
                    try { entries=Catalog.json(Captions.withExtras(provider.getKey(),hints)).optJSONArray("subtitles"); }
                    catch(Exception ignored) {}
                }
                if(entries==null || entries.length()==0) try { entries=Catalog.json(provider.getKey()).optJSONArray("subtitles"); } catch(Exception ignored) {}
                JSONArray result=entries;
                app.runOnUiThread(() -> {
                    if(video.released) return;
                    requests--;
                    collect(result,provider.getValue());
                    restore();
                });
            });
        }
    }
    private void collect(JSONArray list,String provider) {
        for(int i=0;list!=null && i<list.length();i++) {
            JSONObject item=list.optJSONObject(i);
            if(item==null) continue;
            String url=item.optString("url");
            if(!Catalog.https(url) || sidecars.containsKey(url)) continue;
            String language=item.optString("lang","und");
            String release=item.optString("title",item.optString("name",""));
            if(release.contains("://") || release.length()>100) release="";
            sidecars.put(url,language+"   ·   "+provider+"   "+(i+1)+(release.isEmpty()?"":"   ·   "+release));
        }
    }
    void restore() {
        if(!video.ready || manual || video.external[0]!=null) return;
        String desired=prefs.getString("subtitles","off");
        if("off".equals(desired) || desired.isEmpty()) return;
        for(Tracks.Group group:video.engine.getCurrentTracks().getGroups())
            if(group.getType()==C.TRACK_TYPE_TEXT && group.isSelected()) return;
        for(Map.Entry<String,String> entry:sidecars.entrySet()) {
            if(TVPlayback.language(entry.getValue().split(" ")[0]).equals(desired)) {
                manual=true;
                select(0,entry.getKey());
                break;
            }
        }
    }
    final class Menu {
        final ArrayList<String> labels=new ArrayList<>();
        final ArrayList<Runnable> actions=new ArrayList<>();
        void add(String title,Runnable run) { labels.add(title);actions.add(run); }
        void show(String title) {
            new Sheet.Builder(app).setTitle(title).setItems(labels.toArray(new String[0]),(d,i) -> {
                if(!video.released) actions.get(i).run();
            }).setNegativeButton("Back",null).show();
        }
    }
    void tracks(boolean audio) {
        Menu m=new Menu();
        if(audio) {
            m.add("Audio delay    "+video.audioDelay()+" ms",() -> adjust(-1));
            if(Catalog.https(video.uri.toString()) && !app.controls.trailer)
                m.add("Audio from another stream",() -> app.chooseSoundtrack(video));
            if(video.alternateAudio()) m.add("Restore original stream audio",() -> video.audioSource(null));
        }
        else {
            m.add("Off",() -> { off(0);off(1); });
            m.add("Size, style and timing",() -> style(0));
            m.add("Secondary captions",this::secondary);
        }
        int type=audio?C.TRACK_TYPE_AUDIO:C.TRACK_TYPE_TEXT;
        int count=0;
        for(Tracks.Group group:video.engine.getCurrentTracks().getGroups()) {
            if(group.getType()!=type) continue;
            for(int i=0;i<group.length;i++) {
                if(!group.isTrackSupported(i)) continue;
                int index=i;
                Format f=group.getTrackFormat(i);
                String lang=f.language==null?"Track "+(count+1):Locale.forLanguageTag(f.language).getDisplayLanguage();
                String info=f.label==null?"":"  ·  "+f.label;
                if(audio && f.channelCount>0) info+="  ·  "+f.channelCount+" ch";
                count++;
                m.add((group.isTrackSelected(i)?"✓  ":"")+lang+info+(audio && video.alternateAudio()?"  ·  Alternate":"  ·  Embedded"),() -> {
                    if(!video.engine.getCurrentTracks().getGroups().contains(group)) {
                        app.toast("Tracks changed. Pick the track again.");tracks(audio);return;
                    }
                    try {
                        if(!audio) { manual=true;video.clear(0);saved[0]=null; }
                        video.engine.setTrackSelectionParameters(video.engine.getTrackSelectionParameters().buildUpon()
                                .setTrackTypeDisabled(type,false)
                                .setOverrideForType(new TrackSelectionOverride(group.getMediaTrackGroup(),index)).build());
                        if(remember() && f.language!=null) {
                            SharedPreferences.Editor edit=prefs.edit().putString(audio?"soundtrack":"subtitles",TVPlayback.language(f.language));
                            if(audio) edit.putBoolean("original",false);
                            edit.apply();
                        }
                    } catch(IllegalArgumentException stale) { app.toast("This track is no longer available."); }
                });
            }
        }
        if(!audio) extras(m,0);
        m.show((audio?"Audio tracks":"Subtitles")+(count==0?"   ·   No embedded tracks":""));
    }
    void secondary() {
        Menu m=new Menu();
        m.add("Off",() -> off(1));
        m.add("Size, position and timing",() -> style(1));
        extras(m,1);
        m.show("Secondary captions");
    }
    private void extras(Menu m,int slot) {
        if(requests>0) m.add("Loading add-ons…    Refresh",() -> { if(slot==0) tracks(false);else secondary(); });
        for(Map.Entry<String,String> entry:sidecars.entrySet()) {
            String url=entry.getKey();
            m.add((url.equals(video.selected[slot])?"✓  ":"")+entry.getValue(),() -> { manual=true;select(slot,url); });
        }
    }
    private void disableEmbedded() {
        video.engine.setTrackSelectionParameters(video.engine.getTrackSelectionParameters().buildUpon()
                .clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT,true).build());
    }
    private void off(int slot) {
        manual=true;
        video.clear(slot);
        saved[slot]=null;
        if(slot==0) {
            disableEmbedded();
            if(remember()) prefs.edit().putString("subtitles","off").apply();
        }
    }
    private void select(int slot,String url) {
        int request=++video.generation[slot];
        app.toast("Loading subtitles…");
        app.io.execute(() -> {
            try {
                byte[] bytes=Captions.unpack(Catalog.read(url,3*1024*1024));
                Captions file=new Captions(bytes);
                app.runOnUiThread(() -> {
                    if(video.released || request!=video.generation[slot]) return;
                    video.clear(slot);
                    if(slot==0) disableEmbedded();
                    video.selected[slot]=url;
                    video.external[slot]=file;
                    video.refreshText();
                    saved[slot]=bytes;
                    if(slot==0 && remember()) prefs.edit().putString("subtitles",TVPlayback.language(sidecars.get(url).split(" ")[0])).apply();
                    app.toast(sidecars.get(url));
                });
            } catch(Exception bad) {
                app.runOnUiThread(() -> { if(!video.released && request==video.generation[slot]) app.toast("Couldn’t read this subtitle. Try another source."); });
            }
        });
    }
    void save() {
        byte[] bytes=saved[0]!=null?saved[0]:saved[1];
        if(bytes==null) { app.toast("Select an add-on subtitle first.");return; }
        app.io.execute(() -> {
            File folder=app.getExternalFilesDir(android.os.Environment.DIRECTORY_DOWNLOADS);
            if(folder==null) { app.runOnUiThread(() -> app.toast("Storage unavailable."));return; }
            File file=new File(folder,"Captions-"+System.currentTimeMillis()+".srt");
            try(FileOutputStream out=new FileOutputStream(file)) {
                out.write(bytes);
                app.runOnUiThread(() -> app.toast("Saved to "+file));
            } catch(Exception bad) { app.runOnUiThread(() -> app.toast("Unable to save captions.")); }
        });
    }
    private void adjust(int slot) {
        int old=slot<0?video.audioDelay():video.delay[slot];
        Menu m=new Menu();
        for(int change:new int[]{-5000,-1000,-250,-50,0,50,250,1000,5000}) {
            m.add(change==0?"Reset":(change>0?"Later   +":"Earlier   ")+change+" ms",() -> {
                int ms=change==0?0:Math.max(-60000,Math.min(60000,old+change));
                if(slot<0) video.audioDelay(ms);
                else { video.delay[slot]=ms;video.applyStyle(); }
                // Track corrections belong to this playback. Another cut can have a different intro.
                adjust(slot);
            });
        }
        m.show((slot<0?"Audio":"Caption")+" delay    "+old+" ms");
    }
    private void style(int slot) {
        Menu m=new Menu();
        m.add("Delay    "+video.delay[slot]+" ms",() -> adjust(slot));
        m.add("Size    "+FilmSurface.SIZES[video.size[slot]],() -> new Sheet.Builder(app).setTitle("Subtitle size")
                .setSingleChoiceItems(FilmSurface.SIZES,video.size[slot],(d,i) -> {
                    video.size[slot]=i;
                    if(remember()) prefs.edit().putInt("font"+slot,i).apply();
                    video.applyStyle();
                }).show());
        m.add("Style    "+FilmSurface.STYLES[video.style],() -> new Sheet.Builder(app).setTitle("Subtitle style")
                .setSingleChoiceItems(FilmSurface.STYLES,video.style,(d,i) -> {
                    video.style=i;
                    if(remember()) prefs.edit().putInt("captionStyle",i).apply();
                    video.applyStyle();
                }).show());
        for(int step:new int[]{-2,2}) m.add((step<0?"Closer to edge":"Closer to center")+"    "+video.offset[slot]+"%",() -> {
            video.offset[slot]=Math.max(0,Math.min(40,video.offset[slot]+step));
            if(remember()) prefs.edit().putInt("offset"+slot,video.offset[slot]).apply();
            video.applyStyle();
            style(slot);
        });
        m.show(slot==0?"Subtitles":"Secondary captions");
    }
}
