package net.lycro.stremio.tv;

import java.util.*;
import java.util.regex.*;
import java.io.*;
import java.util.zip.*;

/** Bounded sidecar decoder. Built off the main thread, immutable during playback. */
final class Captions {
    private static final Pattern TIME=Pattern.compile("(?:(\\d{1,2}):)?(\\d{1,2}):(\\d{2})[.,](\\d{1,3})");
    private static final int LIMIT=3*1024*1024;
    static String extras(org.json.JSONObject hints) {
        if(hints==null) return "";
        String hash=hints.optString("videoHash","");
        long size=hints.optLong("videoSize",0);
        String filename=hints.optString("filename","").trim();
        List<String> parts=new ArrayList<>();
        if(hash.matches("[a-fA-F0-9]{16}")) parts.add("videoHash="+hash);
        if(size>0) parts.add("videoSize="+size);
        if(filename.length()>0 && filename.length()<=255 && !filename.contains("/") && !filename.contains("\\")
                && !filename.contains("?") && !filename.contains(":")) parts.add("filename="+CatalogCursor.encode(filename));
        StringBuilder suffix=new StringBuilder();
        for(String part:parts) suffix.append(suffix.length()==0?"/":"&").append(part);
        return suffix.toString();
    }
    static String withExtras(String address,String extras) {
        int query=address.indexOf('?');
        int end=query<0?address.length():query;
        if(end<5 || !address.substring(0,end).endsWith(".json")) return address;
        return address.substring(0,end-5)+extras+address.substring(end-5);
    }
    static final class Line {
        final int start,end;
        final String text;
        Line(int a,int b,String value) { start=a;end=b;text=value; }
    }
    private final List<Line> lines=new ArrayList<>();
    private static int timestamp(Matcher m) {
        int hour=m.group(1)==null?0:Integer.parseInt(m.group(1));
        return hour*3600000+Integer.parseInt(m.group(2))*60000+Integer.parseInt(m.group(3))*1000+
                Integer.parseInt((m.group(4)+"00").substring(0,3));
    }
    static byte[] unpack(byte[] bytes) throws Exception {
        if(bytes.length<4) throw new IOException("Empty subtitle");
        InputStream input=new ByteArrayInputStream(bytes);
        if(bytes[0]=='P' && bytes[1]=='K') {
            ZipInputStream zip=new ZipInputStream(input);
            ZipEntry first=zip.getNextEntry();
            if(first==null || first.isDirectory()) throw new IOException("No subtitle");
            input=zip;
        } else if(bytes[0]==31 && bytes[1]==-117) input=new GZIPInputStream(input);
        else return bytes;
        try(InputStream stream=input; ByteArrayOutputStream out=new ByteArrayOutputStream()) {
            byte[] block=new byte[8192];
            for(int n;(n=stream.read(block))!=-1;) {
                if(n+out.size()>LIMIT) throw new IOException("Subtitle too large");
                out.write(block,0,n);
            }
            return out.toByteArray();
        }
    }
    Captions(byte[] bytes) throws Exception {
        String data=new String(bytes,bytes.length>=2 && ((bytes[0]==-1 && bytes[1]==-2)||(bytes[0]==-2 && bytes[1]==-1))?"UTF-16":"UTF-8");
        BufferedReader in=new BufferedReader(new StringReader(data));
        for(String s;(s=in.readLine())!=null && lines.size()<30000;) {
            if(s.length()>8192) continue;
            boolean ass=s.startsWith("Dialogue:");
            if(!ass && !s.contains("-->")) continue;
            Matcher m=TIME.matcher(s);
            if(!m.find()) continue;
            int start=timestamp(m);
            if(!m.find()) continue;
            int end=timestamp(m);
            String text="";
            if(ass) {
                String[] columns=s.split(",",10);
                if(columns.length==10) text=columns[9].replace("\\N","\n");
            } else {
                while((s=in.readLine())!=null && !s.trim().isEmpty() && text.length()<4096)
                    text+=(text.isEmpty()?"":"\n")+s;
            }
            if(end<=start || text.isEmpty() || text.length()>8192) continue;
            text=text.replaceAll("<[^>]{1,256}>|\\{[^}]{1,256}\\}","").replace("&amp;","&").replace("&lt;","<").replace("&gt;",">");
            lines.add(new Line(start,end,text.trim()));
        }
        if(lines.isEmpty()) throw new IOException("No timed cues");
        Collections.sort(lines,(a,b) -> Integer.compare(a.start,b.start));
    }
    String at(int time) {
        int a=0,b=lines.size();
        while(a<b) { int mid=(a+b)>>>1;if(lines.get(mid).start<=time) a=mid+1;else b=mid; }
        for(int i=a-1;i>=0 && i>=a-8;i--) if(lines.get(i).end>time) return lines.get(i).text;
        return "";
    }
}
