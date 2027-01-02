package net.lycro.stremio.tv;

import java.util.*;
import java.net.URLEncoder;
import org.json.*;

/** Mutable cursor scoped to one immutable catalog/filter identity. */
final class CatalogCursor {
    final String title,manifest,type,id,extras;
    final boolean pageable;
    private final Set<String> ids=new HashSet<>();
    private final Set<List<String>> pages=new HashSet<>();
    int offset;
    boolean exhausted;

    CatalogCursor(String title,String manifest,String type,String id,String extras,boolean pageable) {
        this.title=title;
        this.manifest=manifest;
        this.type=type;
        this.id=id;
        this.extras=extras;
        this.pageable=pageable;
    }
    static String encode(String value) {
        try { return URLEncoder.encode(value,"UTF-8").replace("+","%20"); }
        catch(Exception impossible) { throw new AssertionError(impossible); }
    }
    static CatalogCursor top(String type,String filter) {
        return new CatalogCursor(type.equals("movie")?"Popular films":"Popular series",Catalog.BASE+"/manifest.json",type,"top",filter,true);
    }
    static boolean mixed(String type,String id) {
        String kind=type.toLowerCase(Locale.ROOT);
        return kind.contains("trakt") || kind.equals("mixed") || id.startsWith("trakt_list:");
    }
    static List<CatalogCursor> installed(JSONArray records,boolean home) {
        LinkedHashMap<String,CatalogCursor> result=new LinkedHashMap<>();
        for(int i=0;i<records.length();i++) {
            JSONObject record=records.optJSONObject(i);
            JSONObject manifest=record==null?null:record.optJSONObject("manifest");
            if(manifest==null || manifest.optString("id").equals("com.linvo.cinemeta")) continue;
            String url=record.optString("transportUrl"),name=manifest.optString("name","Add-on");
            JSONArray catalogs=manifest.optJSONArray("catalogs");
            for(int j=0;catalogs!=null && j<catalogs.length();j++) {
                JSONObject entry=catalogs.optJSONObject(j);
                if(entry==null) continue;
                CatalogCursor plain=addon(url,name,entry,"");
                if(plain!=null) {
                    result.put(plain.url(),plain);
                    if(home) continue;
                }
                JSONArray extra=entry.optJSONArray("extra"), options=entry.optJSONArray("genres");
                for(int k=0;extra!=null && k<extra.length();k++) {
                    JSONObject spec=extra.optJSONObject(k);
                    if(spec!=null && "genre".equals(spec.optString("name")) && spec.optJSONArray("options")!=null)
                        options=spec.optJSONArray("options");
                }
                for(int g=0;options!=null && g<options.length();g++) {
                    String genre=options.optString(g,"").trim();
                    if(genre.isEmpty()) continue;
                    CatalogCursor filter=addon(url,name,entry,genre);
                    if(filter!=null) result.put(filter.url(),filter);
                }
            }
        }
        return new ArrayList<>(result.values());
    }
    static CatalogCursor addon(String url,String provider,JSONObject item,String genre) {
        String type=item.optString("type"), id=item.optString("id");
        // Trakt's catalog route can be "trakt" even when all its results are films.
        if(type.isEmpty() || id.isEmpty() || (!type.matches("movie|series") && !mixed(type,id))) return null;
        boolean skip=false,required=false;
        for(String field:new String[]{"extra","extraRequired","extraSupported"}) {
            JSONArray list=item.optJSONArray(field);
            for(int i=0;list!=null && i<list.length();i++) {
                JSONObject entry=list.optJSONObject(i);
                String name=entry==null?list.optString(i):entry.optString("name");
                if("skip".equals(name)) {
                    skip=true;
                    required|=field.equals("extraRequired") || (entry!=null && entry.optBoolean("isRequired"));
                }
                else if(field.equals("extraRequired") || (entry!=null && entry.optBoolean("isRequired"))) {
                    if(!"genre".equals(name) || genre.isEmpty()) return null;
                }
            }
        }
        CatalogCursor cursor=new CatalogCursor(item.optString("name",id)+(genre.isEmpty()?"":" · "+genre)+"   ·   "+provider,
            url,type,id,genre.isEmpty()?"":"genre="+encode(genre),skip);
        cursor.initialSkip=required;
        return cursor.url()==null?null:cursor;
    }
    private boolean initialSkip;
    CatalogCursor fresh() {
        CatalogCursor copy=new CatalogCursor(title,manifest,type,id,extras,pageable);
        copy.initialSkip=initialSkip;
        return copy;
    }
    String url() {
        String params=extras;
        if(pageable && (offset>0 || initialSkip)) params+=(params.isEmpty()?"":"&")+"skip="+offset;
        return Account.endpoint(manifest,"catalog/"+encode(type)+"/"+encode(id)+(params.isEmpty()?"":"/"+params));
    }
    static boolean placeholder(JSONObject item) {
        return item.optString("name").trim().matches("(?i)no content available[.!]?");
    }
    JSONArray accept(JSONArray raw) {
        JSONArray fresh=new JSONArray();
        if(exhausted) return fresh;
        List<String> fingerprint=new ArrayList<>();
        for(int i=0;i<raw.length();i++) {
            JSONObject item=raw.optJSONObject(i);
            if(item==null || item.optString("id").isEmpty()) continue;
            String kind=item.optString("type",type);
            if(!kind.matches("movie|series") || placeholder(item)) continue;
            String identity=kind+":"+item.optString("id");
            fingerprint.add(identity);
            if(ids.add(identity)) fresh.put(item);
        }
        offset+=raw.length();
        Collections.sort(fingerprint);
        exhausted=!pageable || fingerprint.isEmpty() || !pages.add(fingerprint);
        return fresh;
    }
}
