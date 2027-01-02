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
    private static final class Sidecar {
        final String code,label;
        Sidecar(String language,String description) {
            code=TVPlayback.language(language);
            label=description;
        }
    }
    private final Map<String,Sidecar> sidecars=new LinkedHashMap<>();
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
            String language=item.optString("lang",item.optString("language","und"));
            String release=item.optString("title",item.optString("name",item.optString("release",item.optString("filename",""))));
            if(release.contains("://") || release.length()>140) release="";
            String kind=TVPlayback.captionKind(release,item.optBoolean("forced") || item.optBoolean("isForced"),
                    item.optBoolean("cc") || item.optBoolean("closedCaptions"),
                    item.optBoolean("sdh") || item.optBoolean("hearingImpaired") || item.optBoolean("isHearingImpaired"));
            if(language.equalsIgnoreCase("pob")) kind+="   ·   Brazil";
            sidecars.put(url,new Sidecar(language,kind+"   ·   "+provider+(release.isEmpty()?"":"   ·   "+release)));
        }
    }
    void restore() {
        if(!video.ready || manual || video.external[0]!=null) return;
        String desired=prefs.getString("subtitles","off");
        if("off".equals(desired) || desired.isEmpty()) return;
        for(Tracks.Group group:video.engine.getCurrentTracks().getGroups())
            if(group.getType()==C.TRACK_TYPE_TEXT && group.isSelected()) return;
        for(Map.Entry<String,Sidecar> entry:sidecars.entrySet()) {
            if(entry.getValue().code.equals(desired)) {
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
        void show(String title) { show(title,null); }
        void show(String title,Runnable back) {
            new Sheet.Builder(app).setTitle(title).setItems(labels.toArray(new String[0]),(d,i) -> {
                if(!video.released) actions.get(i).run();
            }).setNegativeButton(back==null?"Back":"Change language",back==null?null:(d,i) -> back.run()).show();
        }
    }
    private final class Languages {
        final Map<String,Menu> groups=new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        String selected="";
        void add(String code,String title,boolean active,Runnable choose) {
            String lang=TVPlayback.languageName(code);
            Menu choices=groups.get(lang);
            if(choices==null) { choices=new Menu();groups.put(lang,choices); }
            if(active) selected=lang;
            choices.add((active?"✓  ":"")+(choices.labels.size()+1)+"    "+title,choose);
        }
        void append(Menu menu,int slot) {
            Runnable again=() -> { if(slot==0) tracks(false);else secondary(); };
            for(Map.Entry<String,Sidecar> entry:sidecars.entrySet()) {
                String url=entry.getKey();
                Sidecar file=entry.getValue();
                add(file.code,file.label,url.equals(video.selected[slot]),() -> { if(slot==0) manual=true;select(slot,url); });
            }
            if(requests>0) menu.add("Loading add-ons…    Refresh",again);
            appendGroups(menu,slot==0?"Subtitles":"Secondary captions",again);
        }
        void appendGroups(Menu menu,String heading,Runnable again) {
            for(Map.Entry<String,Menu> entry:groups.entrySet()) {
                String language=entry.getKey();
                Menu choices=entry.getValue();
                menu.add((language.equals(selected)?"✓  ":"")+language+"    ·    "+choices.labels.size()+"    ›",
                    () -> choices.show(language+"    ·    "+heading,again));
            }
        }
    }
    private String embedded(Format f,String label) {
        String mime=f.sampleMimeType==null?"":f.sampleMimeType;
        String kind=TVPlayback.captionKind(label,(f.selectionFlags&C.SELECTION_FLAG_FORCED)!=0,
                (f.roleFlags&C.ROLE_FLAG_CAPTION)!=0 || mime.contains("cea-"),
                (f.roleFlags&C.ROLE_FLAG_DESCRIBES_MUSIC_AND_SOUND)!=0);
        String format=mime.substring(mime.lastIndexOf('/')+1).replaceFirst("^x-","").toUpperCase(Locale.ROOT);
        if(format.equals("SUBRIP")) format="SRT";
        return kind+"  ·  Embedded"+(format.isEmpty()?"":"  ·  "+format)+label;
    }
    private String audioLabel(Format f) {
        String codec=f.sampleMimeType==null?"Audio":f.sampleMimeType.substring(f.sampleMimeType.lastIndexOf('/')+1).toUpperCase(Locale.ROOT);
        if(codec.equals("MP4A-LATM")) codec="AAC";
        if(codec.equals("EAC3")) codec="Dolby Digital Plus";
        if(codec.equals("AC3")) codec="Dolby Digital";
        StringBuilder info=new StringBuilder(codec);
        if(f.channelCount>0) info.append("  ·  ").append(f.channelCount).append(" ch");
        if(f.bitrate>0) info.append("  ·  ").append(f.bitrate/1000).append(" kbps");
        if((f.roleFlags&C.ROLE_FLAG_COMMENTARY)!=0) info.append("  ·  Commentary");
        if((f.roleFlags&C.ROLE_FLAG_DESCRIBES_VIDEO)!=0) info.append("  ·  Audio description");
        if((f.roleFlags&C.ROLE_FLAG_DUB)!=0) info.append("  ·  Dub");
        if(f.label!=null && !f.label.contains("://") && !f.label.isEmpty()) info.append("  ·  ").append(f.label);
        return info.append(video.alternateAudio()?"  ·  Alternate":"  ·  Embedded").toString();
    }

    private void choose(TrackGroup requested,int index,String code,boolean audio) {
        // Media3 rebuilds Tracks.Group after selection and buffering. Match the
        // underlying media group and track rather than an old selection snapshot.
        int type=audio?C.TRACK_TYPE_AUDIO:C.TRACK_TYPE_TEXT;
        for(Tracks.Group live:video.engine.getCurrentTracks().getGroups()) {
            if(live.getType()!=type || !requested.equals(live.getMediaTrackGroup()) || index>=live.length) continue;
            if(!live.isTrackSupported(index,audio)) {
                app.toast("This device cannot decode this track. Choose another track or stream.");
                tracks(audio);
                return;
            }
            try {
                TrackSelectionParameters.Builder builder=video.engine.getTrackSelectionParameters().buildUpon()
                    .setTrackTypeDisabled(type,false).clearOverridesOfType(type)
                    .setOverrideForType(new TrackSelectionOverride(live.getMediaTrackGroup(),index));
                if(audio) {
                    // Retain the choice across adaptive group changes within a stream.
                    if(!code.isEmpty()) builder.setPreferredAudioLanguage(code);
                } else {
                    manual=true;video.clear(0);saved[0]=null;
                }
                video.engine.setTrackSelectionParameters(builder.build());
                if(audio) {
                    confirmAudio(live.getMediaTrackGroup(),index,code,++audioRequest,0);
                } else if(remember() && !code.isEmpty()) prefs.edit().putString("subtitles",code).apply();
                return;
            } catch(IllegalArgumentException stale) { break; }
        }
        app.toast("Tracks changed. Pick the track again.");
        tracks(audio);
    }

    private int audioRequest;
    private void confirmAudio(TrackGroup target,int index,String code,int request,int retry) {
        video.postDelayed(() -> {
            if(video.released || request!=audioRequest || app.controls==null || app.controls.video!=video) return;
            TrackSelectionOverride command=video.engine.getTrackSelectionParameters().overrides.get(target);
            if(command==null || !command.trackIndices.contains(index)) return;
            for(Tracks.Group live:video.engine.getCurrentTracks().getGroups()) {
                if(!target.equals(live.getMediaTrackGroup()) || !live.isTrackSelected(index)) continue;
                if(remember() && !code.isEmpty() && !app.controls.trailer)
                    prefs.edit().putString("soundtrack",code).putBoolean("original",false).apply();
                app.toast("Audio   ·   "+TVPlayback.languageName(code));
                return;
            }
            if(retry<15) confirmAudio(target,index,code,request,retry+1);
            else app.toast("Audio did not switch. Try another track or source.");
        },250);
    }

    void tracks(boolean audio) {
        Menu m=new Menu();
        if(!audio) {
            m.add("Off",() -> { off(0);off(1); });
            m.add("Size, style and timing",() -> style(0));
            m.add("Secondary captions",this::secondary);
        }
        int type=audio?C.TRACK_TYPE_AUDIO:C.TRACK_TYPE_TEXT;
        Languages languages=new Languages();
        for(Tracks.Group group:video.engine.getCurrentTracks().getGroups()) {
            if(group.getType()!=type) continue;
            for(int i=0;i<group.length;i++) {
                if(!audio && !group.isTrackSupported(i)) continue;
                int index=i;
                Format f=group.getTrackFormat(i);
                String code=audio?TVPlayback.audioLanguage(f.language,f.label):TVPlayback.language(f.language);
                String info=f.label==null || f.label.contains("://")?"":"  ·  "+f.label;
                String label=audio?audioLabel(f):embedded(f,info);
                if(audio && !group.isTrackSupported(i,true)) label+="  ·  Unsupported";
                languages.add(code,label,group.isTrackSelected(i),() -> choose(group.getMediaTrackGroup(),index,code,audio));
            }
        }
        if(audio) {
            languages.appendGroups(m,"Audio tracks",() -> tracks(true));
            if(languages.groups.isEmpty()) m.add("No audio tracks yet    ·    Refresh",() -> tracks(true));
            m.add("Audio delay    "+video.audioDelay()+" ms",() -> adjust(-1));
            if(Catalog.https(video.uri.toString()) && !app.controls.trailer)
                m.add("Audio from another stream",() -> app.chooseSoundtrack(video));
            if(video.alternateAudio()) m.add("Restore original stream audio",() -> video.audioSource(null));
        } else languages.append(m,0);
        m.show(audio?"Audio tracks   ·   Choose language":languages.groups.isEmpty()?"Subtitles   ·   No tracks yet":"Subtitles   ·   Choose language");
    }
    void secondary() {
        Menu m=new Menu();
        m.add("Off",() -> off(1));
        m.add("Size, position and timing",() -> style(1));
        new Languages().append(m,1);
        m.show("Secondary captions");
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
                    if(slot==0 && remember()) prefs.edit().putString("subtitles",sidecars.get(url).code).apply();
                    app.toast(TVPlayback.languageName(sidecars.get(url).code)+"   ·   "+sidecars.get(url).label);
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
        video.adjusting=true;
        video.applyStyle();
        Sheet.timing(app,slot<0?"Audio delay":"Caption delay",slot<0?video.audioDelay():video.delay[slot],change -> {
            int old=slot<0?video.audioDelay():video.delay[slot];
            int ms=change==0?0:Math.max(-60000,Math.min(60000,old+change));
            if(slot<0) video.audioDelay(ms);
            else { video.delay[slot]=ms;video.applyStyle(); }
            return ms;
        },() -> {
            video.adjusting=false;
            if(!video.released) video.applyStyle();
        });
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
