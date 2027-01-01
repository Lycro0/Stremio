package net.lycro.stremio.tv;

import org.json.JSONObject;
import java.util.Random;
import java.io.IOException;

public final class TVTests {
    private static int checks;
    static void check(boolean value) {
        if (!value) throw new AssertionError("Check "+checks+" failed");
        checks++;
    }
    public static void main(String[] args) throws Exception {
        String manifest="https://example.test/config/abc%2F123/manifest.json?profile=viewer";
        check("https://example.test/config/abc%2F123/stream/series/tt123:1:2.json?profile=viewer".equals(
                Account.endpoint(manifest,"stream/series/tt123:1:2")));
        for (String bad:new String[]{"http://example.test/manifest.json","file:///test/manifest.json","https://user@example.test/manifest.json","https://example.test/notmanifest.json","https://example.test/manifest.json#frag"})
            check(Account.endpoint(bad,"stream/movie/tt123")==null);
        JSONObject addon=new JSONObject("{types:['movie','series'],resources:['stream','meta'],idPrefixes:['tt']}");
        check(Account.streams(addon,"series","tt123:1:2"));
        check(!Account.streams(addon,"series","kitsu:123"));
        check(!Account.streams(addon,"channel","tt123"));
        JSONObject rule=new JSONObject("{types:['movie','series'],resources:[{name:'stream',types:['movie'],idPrefixes:['tt']}]}");
        check(Account.streams(rule,"movie","tt123"));
        check(!Account.streams(rule,"series","tt123:1:2"));
        check(!Account.streams(new JSONObject("{resources:['meta']}"),"movie","tt123"));
        JSONObject series=new JSONObject("{type:'series',id:'tt123',name:'Example'}");
        JSONObject original=Account.mutation(series,null,true,null,0,0,"2026");
        check(!original.getBoolean("removed"));
        original.getJSONObject("state").put("watched","keep").put("lastWatched","2026");
        JSONObject changed=Account.mutation(series,original,null,"tt123:1:4",30000,90000,"2027");
        check(changed.getJSONObject("state").getInt("timeOffset")==30000);
        check(original.getJSONObject("state").getInt("timeOffset")==0);
        check(changed.getJSONObject("state").getString("watched").equals("keep"));
        check(Account.mutation(series,changed,false,null,0,0,"2028").getBoolean("removed"));
        for (String id:new String[]{"tt1:2:1","tt1234","tt123:1:2"}) {
            try { Account.mutation(series,changed,null,id,100,1000,id.equals("tt123:1:2")?"2025":"2028"); check(false); }
            catch (IOException expected) { check(true); }
        }
        check(Updates.newer("5.10.0","5.9.0"));
        for (String version:new String[]{"5.0.0","4.99.99","5.0.1-beta","6","5.1.0/../../","05.2.0"}) check(!Updates.newer(version,"5.0.0"));
        String hash="abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789";
        JSONObject release=new JSONObject("{tag_name:'v5.1.0',draft:false,prerelease:false,assets:[{state:'uploaded',name:'Stremio-TV-5.1.0.apk',size:20000,digest:'sha256:"+hash+"'}]}");
        check(Updates.select(release,"5.0.0").url.equals("https://github.com/Lycro0/Stremio/releases/download/v5.1.0/Stremio-TV-5.1.0.apk"));
        check(Updates.select(release,"5.1.0")==null);
        check(Updates.select(release.put("draft",true),"5.0.0")==null);
        release.put("draft",false).getJSONArray("assets").getJSONObject(0).put("digest","wrong");
        try { Updates.select(release,"5.0.0"); check(false); } catch (IOException expected) { check(true); }
        Random random=new Random(50001);
        for(int i=0;i<50;i++) {
            int season=random.nextInt(20), episode=random.nextInt(1000);
            String video="tt123:"+season+":"+episode;
            int offset=random.nextInt(90000);
            JSONObject state=Account.mutation(series,original,null,video,offset,90000,"2027").getJSONObject("state");
            check(state.getString("video_id").equals(video) && state.getInt("timeOffset")==offset && state.getString("watched").equals("keep"));
        }
        System.out.println(checks+" TV checks passed for accounts, providers, progress and update selection.");
    }
}
