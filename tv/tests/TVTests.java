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
        check(Catalog.identity(new JSONObject("{type:'series',id:'tt12343534',name:'呪術廻戦'}"))[0].equals("jujutsu_kaisen"));
        check(Catalog.identity(new JSONObject("{type:'movie',id:'tt14331144',year:2021}"))[0].equals("jujutsu_kaisen_0_the_movie"));
        check(Catalog.identity(new JSONObject("{type:'series',releaseInfo:'',released:'2020-10-03'}"))[1].equals("2020"));
        String parent="https://www.rottentomatoes.com/tv/jujutsu_kaisen";
        String seasonRecord="<script type=\"application/ld+json\">{'@type':'TVSeason',url:'"+parent+"/s01',partOfSeries:{'@type':'TVSeries',name:'Jujutsu Kaisen',url:'"+parent+"',startDate:'2020-10-03'},video:{sourceOrganization:'MPX',name:'Season 1 Trailer',contentUrl:'"+parent+"/s01/videos/nCNfJTlYRMs_'}}</script>";
        check(Catalog.seasonTrailer(seasonRecord,parent,"jujutsu_kaisen","2020").equals("nCNfJTlYRMs_"));
        check(Catalog.seasonTrailer(seasonRecord,parent,"jujutsu_kaisen","2021").isEmpty());
        check(Catalog.seasonTrailer(seasonRecord,parent,"other","2020").isEmpty());
        check(Catalog.seasonTrailer(seasonRecord,parent,"jujutsu_kaisen_0","2020").isEmpty());
        String manifest="https://example.test/config/abc%2F123/manifest.json?profile=viewer";
        check(VideoPolicy.baseLayer("dvhe.07.06",true,0));
        check(!VideoPolicy.baseLayer("dvhe.07.06",false,0));
        check(!VideoPolicy.baseLayer("dvhe.08.06",true,0));
        check(VideoPolicy.baseLayer("dvh1.08.09",false,1));
        check(!VideoPolicy.baseLayer("dvhe.07.06",true,2));
        for(String c:new String[]{null,"","dvhe.05.06","avc1.4d","dva1.09.06","dvhe.10.05"})
            check(!VideoPolicy.baseLayer(c,true,1));
        check(VideoPolicy.missingFrame(2000,6700,false,true));
        check(!VideoPolicy.missingFrame(2000,6700,true,true));
        check(!VideoPolicy.missingFrame(2000,6700,false,false));
        check(!VideoPolicy.missingFrame(2000,6100,false,true));
        org.json.JSONArray eps=new org.json.JSONArray("[{id:'special',season:0,episode:1},{id:'later',season:2,episode:1},{id:'ep2',season:1,number:2},{id:'ep1',season:1,episode:1}]");
        check(Browsing.startEpisode(eps,"").equals("ep1"));
        check(Browsing.startEpisode(eps,"ep2").equals("ep2"));
        check(Browsing.startEpisode(eps,"removed").equals("ep1"));
        check(Browsing.startEpisode(null,"").isEmpty());
        check(Browsing.startEpisode(null,"saved").equals("saved"));
        check(Browsing.startEpisode(new org.json.JSONArray("[{id:'special',season:0,episode:1}]"),"").equals("special"));
        check(Browsing.shift(400,190,540,12)==62);
        check(Browsing.shift(-8,190,540,12)==-20);
        check(Browsing.shift(16,190,540,12)==0);
        check(Browsing.prefetch(600,1150,196) && !Browsing.prefetch(500,1150,196));
        JSONObject trakt=new JSONObject("{id:'trakt',name:'Trakt'}");
        org.json.JSONArray lists=new org.json.JSONArray();
        for(int i=0;i<25;i++) lists.put(new JSONObject("{type:'movie',id:'list-"+i+"',name:'My films',extraSupported:['skip']}"));
        lists.put(new JSONObject("{id:'series',type:'series',extra:[{name:'skip',isRequired:true},{name:'genre',isRequired:true,options:['A','B']}]}"));
        lists.put(lists.get(2));
        lists.put(new JSONObject("{id:'search',type:'movie',extraRequired:['search']}"));
        org.json.JSONArray installed=new org.json.JSONArray().put(new JSONObject().put("manifest",trakt.put("catalogs",lists)).put("transportUrl",manifest));
        java.util.List<CatalogCursor> home=CatalogCursor.installed(installed,true);
        check(home.size()==27 && home.get(24).id.equals("list-24"));
        check(home.get(26).fresh().url().contains("genre=B&skip=0.json"));
        lists.put(new JSONObject("{id:'trakt_list:viewer:42',type:'trakt',name:'My list',extra:[{name:'skip'}]}"));
        lists.put(new JSONObject("{id:'custom',type:'mixed',name:'Mixed'}"));
        lists.put(new JSONObject("{id:'trakt_list:legacy',type:'other',name:'Legacy'}"));
        lists.put(new JSONObject("{id:'year',type:'movie',extraRequired:['genre','skip'],genres:['A & B','A & B']}"));
        lists.put(new JSONObject("{id:'search',type:'trakt',extra:[{name:'search',isRequired:true}]}"));
        home=CatalogCursor.installed(installed,true);
        check(home.size()==31 && CatalogCursor.installed(installed,false).size()==31);
        CatalogCursor mixed=home.get(27);
        check(mixed.url().endsWith("catalog/trakt/trakt_list%3Aviewer%3A42.json?profile=viewer"));
        check(mixed.accept(new org.json.JSONArray("[{type:'series',id:'tt1'},{type:'movie',id:'tt1'},{type:'movie',id:'tt1'}]")).length()==2);
        check(mixed.url().endsWith("skip=3.json?profile=viewer"));
        check(home.get(30).url().contains("genre=A%20%26%20B&skip=0.json"));
        check(home.get(30).accept(new org.json.JSONArray("[{id:'fake',name:'No Content Available'}]")).length()==0);
        check(TVPlayback.captionKind("English [CC]",false,false,false).equals("CC"));
        check(TVPlayback.captionKind("forced",false,false,true).equals("Forced"));
        check(TVPlayback.captionKind("English",false,false,true).equals("SDH"));
        check(TVPlayback.captionKind("Accident",false,false,false).equals("Subtitles"));
        check(TVPlayback.audioLanguage("und","Japanese 5.1").equals("ja"));
        check(TVPlayback.audioLanguage(null,"[KOR] Main").equals("ko"));
        check(TVPlayback.audioLanguage("eng","Korean").equals("en"));
        check(TVPlayback.audioLanguage("und","Stereo AAC").isEmpty());
        check(TVPlayback.audioLanguage("und","https://example.org/Japanese").isEmpty());
        check(TVPlayback.audioLanguage("pt-BR","Stereo").equals("pt"));
        check(TVPlayback.languageName(TVPlayback.language("eng")).equals("English"));
        check(TVPlayback.language("pob").equals("pt") && TVPlayback.language("fre").equals("fr"));
        check(TVPlayback.languageName(TVPlayback.language(null)).equals("Unknown language"));
        String hint=Captions.extras(new JSONObject("{videoHash:'0123456789abcdef',videoSize:12345,filename:'Film A.mkv'}"));
        check(hint.equals("/videoHash=0123456789abcdef&videoSize=12345&filename=Film%20A.mkv"));
        check(Captions.withExtras("https://example.test/tt1.json?q=.json",hint).equals("https://example.test/tt1"+hint+".json?q=.json"));
        check(Captions.extras(new JSONObject("{filename:'https://x/a?secret',videoSize:-1}")).isEmpty());
        for(int trial=0;trial<60;trial++) {
            CatalogCursor page=CatalogCursor.addon(manifest,"Catalog",new JSONObject("{type:'series',id:'a/b',extra:[{name:'skip'},{name:'genre',isRequired:true}]}"),"Sci Fi");
            check(page.url().endsWith("catalog/series/a%2Fb/genre=Sci%20Fi.json?profile=viewer"));
            int fresh=0,raw=0;
            org.json.JSONArray list=null;
            for(int n=0;n<6;n++) {
                list=new org.json.JSONArray();
                int count=12+trial%25;
                for(int j=0;j<count;j++) list.put(new JSONObject().put("id","tt"+(n*(count-1)+j)));
                raw+=count;
                fresh+=page.accept(list).length();
                check(!page.exhausted && page.url().contains("&skip="+raw+".json?profile=viewer"));
            }
            check(fresh==raw-5 && fresh>49);
            check(page.accept(list).length()==0 && page.exhausted);
            Scrub scrub=new Scrub();
            int position=trial*100;
            for(long at:new long[]{0,100,700,1600,3000}) scrub.move(1,at,position,600000);
            check(scrub.value()==position+220000);
            check(scrub.finish()==position+220000 && scrub.finish()==-1);
            scrub.move(-1,1,position,600000);
            check(scrub.finish()==0);
            scrub.point(2,600000);
            check(scrub.finish()==599999);
        }
        Captions subtitles=new Captions(("WEBVTT\n\n00:03.000 --> 00:05.500\n<i>later</i>\n\n1\n00:00:01,100 --> 00:00:03,000\nfirst\nline\n").getBytes("UTF-8"));
        check(subtitles.at(1100).equals("first\nline"));
        check(subtitles.at(3000).equals("later"));
        check(subtitles.at(5500).isEmpty() && subtitles.at(-1).isEmpty());
        check(new Captions("Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,test".getBytes("UTF-8")).at(2000).equals("test"));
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
        java.net.URI base=java.net.URI.create("https://example.akamaized.net/v/master.m3u8");
        String playlists="#EXT-X-STREAM-INF:RESOLUTION=1920x1080,CODECS=avc1\nlarge.m3u8\n#EXT-X-STREAM-INF:RESOLUTION=960x540,CODECS=avc1\nsmall.m3u8\n";
        check(Catalog.playlist(base,playlists).endsWith("/v/large.m3u8"));
        check(Catalog.playlist(base,playlists,720).endsWith("/v/small.m3u8"));
        check(Catalog.playlist(base,playlists.replace("large.m3u8","https://example.org/bad.m3u8")).endsWith("/v/small.m3u8"));
        String full="#EXT-X-STREAM-INF:BANDWIDTH=9500000,RESOLUTION=1920x1080,CODECS=avc1\nfull.m3u8?quality=hd\n";
        check(Catalog.playlist(base,playlists+full).endsWith("/full.m3u8?quality=hd"));
        check(Catalog.playlist(base,full+playlists).endsWith("/full.m3u8?quality=hd"));
        check(Catalog.playlist(base,full.replace("1920x1080","3840x2160")+playlists).endsWith("/large.m3u8"));
        check(Catalog.playlist(base,full.replace("full.m3u8","bad path")+playlists).endsWith("/large.m3u8"));
        check(Catalog.playlist(base,playlists.replace("small.m3u8","https://example.org/bad.m3u8")).endsWith("/v/large.m3u8"));
        check(Catalog.playlist(base,playlists.replace("avc1","hevc")).isEmpty());
        check(Catalog.playlist(base,playlists.replace("CODECS","AUDIO")).isEmpty());
        check(TVPlayback.lookup("tt123:2:3",61099).endsWith("duration_ms=61000&imdb_id=tt123&season=2&episode=3"));
        check(TVPlayback.lookup("tt123:1:3&extra",321000)==null);
        JSONObject response=new JSONObject("{intro:[{start_ms:500,end_ms:11000},{start_ms:-200,end_ms:0},{}],credits:[{start_ms:55000}]}");
        java.util.List<TVPlayback.Segment> ranges=TVPlayback.segments(response,60000);
        check(ranges.size()==2 && ranges.get(0).opening() && ranges.get(1).end==60000);
        check(ranges.get(0).contains(500) && !ranges.get(0).contains(11000));
        check(TVPlayback.language("kor").equals("ko") && TVPlayback.language("Korean, English").equals("ko"));
        check(TVPlayback.language("Japanese").equals("ja") && TVPlayback.language("en-US").equals("en"));
        Random random=new Random(50001);
        for(int i=0;i<50;i++) {
            int season=random.nextInt(20), episode=random.nextInt(1000);
            String video="tt123:"+season+":"+episode;
            int offset=random.nextInt(90000);
            JSONObject state=Account.mutation(series,original,null,video,offset,90000,"2027").getJSONObject("state");
            check(state.getString("video_id").equals(video) && state.getInt("timeOffset")==offset && state.getString("watched").equals("keep"));
        }
        JSONObject scores=new JSONObject("{type:'show',ids:{imdb:'tt123'},ratings:[{source:'trakt',value:8,score:80},{source:'letterboxd',value:3.7,score:74},{source:'metacritic',value:65}]}");
        check(TitleScores.parse(scores,"tt124","series","mdb").isEmpty());
        check(TitleScores.parse(scores,"tt123","movie","mdb").isEmpty());
        check(TitleScores.parse(scores,"tt123","series","mdb").get("trakt").equals("80%"));
        check(TitleScores.parse(scores,"tt123","series","mdb").get("letterboxd").equals("74%"));
        check(TitleScores.parse(scores,"tt123","series","mdb").get("metacritic").equals("65/100"));
        JSONObject omdb=new JSONObject("{Type:'movie',Response:'True',imdbID:'tt123',Metascore:'94'}");
        check(TitleScores.parse(omdb,"tt123","movie","omdb").get("metacritic").equals("94/100"));
        check(TitleScores.parse(omdb,"tt123","series","omdb").isEmpty());
        check(TitleScores.parse(omdb.put("Response","False"),"tt123","movie","omdb").isEmpty());
        check(TitleScores.tmdb("data-percent=\"93.4\"").equals("93%"));
        check(TitleScores.tmdb("data-percent=\"105\"").isEmpty());
        check(TitleScores.parse(new JSONObject("{type:'series',id:'tt123',ratings:{trakt:'11/10',letterboxd:'3.7',bad:80}}"),"tt123","series","addon").size()==1);
        check(TVPlayback.time(3070000).equals("51:10"));
        check(TVPlayback.time(3671000).equals("1:01:11"));
        check(TVPlayback.progress(3070000,3220000)==9534);
        check(TVPlayback.target(3000,10000,-10)==0);
        check(TVPlayback.target(3000,10000,10)==9999);
        check(TVPlayback.target(100,Integer.MAX_VALUE,5)==5100);
        check(TVPlayback.progress(Integer.MAX_VALUE,Integer.MAX_VALUE)==10000);
        check(TVPlayback.progress(123,-1)==0);
        check(OfflineFile.supported("video/mp4; charset=utf-8",800,OfflineFile.RESERVE+800));
        check(!OfflineFile.supported("video/mp4",800,OfflineFile.RESERVE+799));
        check(!OfflineFile.supported("application/vnd.apple.mpegurl",100,Long.MAX_VALUE));
        check(!OfflineFile.supported("text/html",100,Long.MAX_VALUE));
        check(!OfflineFile.supported("video/webm",-1,Long.MAX_VALUE));
        check(!OfflineFile.supported("video/mp4",Long.MAX_VALUE,Long.MAX_VALUE));
        check(OfflineFile.video("1234ftyp1234".getBytes("US-ASCII"),12));
        check(!OfflineFile.video("#EXTM3U\\n".getBytes("US-ASCII"),9));
        AccountFlow.run();
        JSONObject ep=new JSONObject("{season:2,episode:3,title:'The Return',released:'2026-12-09'}");
        for (String q:new String[]{"3","E03","S02E03","s2 e3","return","2026-12"}) check(Browsing.matchesEpisode(ep,q));
        for (String q:new String[]{"S01E03","S2E34","4","9023230923200932809"}) check(!Browsing.matchesEpisode(ep,q));
        org.json.JSONArray options=new org.json.JSONArray("[{name:'4K',url:'https://a'},{name:'[RD+] 1080p',url:'https://b'},{name:'cached',url:'https://a'},{}]");
        check(Browsing.ranked(options,true).get(0).getString("url").equals("https://b"));
        check(Browsing.ranked(options,false).get(0).getString("url").equals("https://a"));
        check(Browsing.ranked(options,true).size()==2);
        java.util.List<JSONObject> pool=new java.util.ArrayList<>();
        org.json.JSONArray incoming=new org.json.JSONArray();
        for (int i=0;i<75;i++) incoming.put(new JSONObject().put("type","series").put("background","https://images.example.test/poster").put("id","tt"+i));
        Browsing.add(pool,new org.json.JSONArray().put(incoming.get(0)),-1,random);
        int current=Browsing.add(pool,incoming,0,random);
        check(pool.size()==75 && pool.get(current)==incoming.get(0));
        check(Browsing.add(pool,incoming,current,random)==current && pool.size()==75);
        check(Browsing.selection(pool,"movie",false).isEmpty());
        check(Browsing.selection(pool,"series",true).size()==75);
        java.util.Set<String> history=new java.util.HashSet<>();
        HeroDeck deck=new HeroDeck(history);
        java.util.Set<String> blocked=java.util.Collections.singleton("tt2");
        for(int i=0;i<74;i++) {
            check(deck.move(1,pool,blocked));
            check(!blocked.contains(Account.id(deck.current())) && history.size()==i+1);
            java.util.Collections.shuffle(pool,random);
        }
        JSONObject last=deck.current();
        check(!deck.move(1,pool,blocked) && deck.current()==last);
        check(deck.move(-1,pool,blocked) && deck.move(1,pool,blocked) && deck.current()==last);
        System.out.println(checks+" TV checks passed for accounts, providers, progress and update selection.");
    }
}
