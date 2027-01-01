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
    static CatalogCursor addon(String url,String provider,JSONObject item,String genre) {
        String type=item.optString("type"), id=item.optString("id");
        if(!type.matches("movie|series") || id.isEmpty()) return null;
        boolean skip=false;
        for(String field:new String[]{"extra","extraRequired","extraSupported"}) {
            JSONArray list=item.optJSONArray(field);
            for(int i=0;list!=null && i<list.length();i++) {
                JSONObject entry=list.optJSONObject(i);
                String name=entry==null?list.optString(i):entry.optString("name");
                if("skip".equals(name)) skip=true;
                else if(field.equals("extraRequired") || (entry!=null && entry.optBoolean("isRequired"))) {
                    if(!"genre".equals(name) || genre.isEmpty()) return null;
                }
            }
        }
        CatalogCursor cursor=new CatalogCursor(item.optString("name",id)+(genre.isEmpty()?"":" · "+genre)+"   ·   "+provider,
            url,type,id,genre.isEmpty()?"":"genre="+encode(genre),skip);
        return cursor.url()==null?null:cursor;
    }
    CatalogCursor fresh() { return new CatalogCursor(title,manifest,type,id,extras,pageable); }
    String url() {
        String params=extras;
        if(pageable && offset>0) params+=(params.isEmpty()?"":"&")+"skip="+offset;
        return Account.endpoint(manifest,"catalog/"+type+"/"+encode(id)+(params.isEmpty()?"":"/"+params));
    }
    JSONArray accept(JSONArray raw) {
        JSONArray fresh=new JSONArray();
        if(exhausted) return fresh;
        List<String> fingerprint=new ArrayList<>();
        for(int i=0;i<raw.length();i++) {
            JSONObject item=raw.optJSONObject(i);
            if(item==null || item.optString("id").isEmpty()) continue;
            String identity=item.optString("type",type)+":"+item.optString("id");
            fingerprint.add(identity);
            if(ids.add(identity)) fresh.put(item);
        }
        offset+=raw.length();
        Collections.sort(fingerprint);
        exhausted=!pageable || fingerprint.isEmpty() || !pages.add(fingerprint);
        return fresh;
    }
}
