package net.lycro.stremio.tv;

import java.io.*;
import java.util.Locale;
import java.net.URI;
import javax.net.ssl.HttpsURLConnection;

/** Only complete, single video files. Never persist a provider link or an unfinished file as playable. */
final class OfflineFile {
    static final long RESERVE=384L*1024*1024;
    volatile boolean cancelled;
    volatile long bytes, total;
    static boolean supported(String content,long size,long free) {
        if (content==null || size<=0 || free<RESERVE || size>free-RESERVE) return false;
        String type=content.toLowerCase(Locale.ROOT).split(";",2)[0].trim();
        return type.matches("video/(mp4|webm|quicktime|x-matroska|x-m4v|x-msvideo)|application/octet-stream");
    }
    static boolean video(byte[] b,int n) {
        return n>=12 && ((b[4]=='f' && b[5]=='t' && b[6]=='y' && b[7]=='p') ||
                (b[0]==0x1a && b[1]==0x45 && (b[2]&255)==0xdf && (b[3]&255)==0xa3) ||
                (b[0]=='R' && b[1]=='I' && b[2]=='F' && b[3]=='F' && b[8]=='A' && b[9]=='V' && b[10]=='I'));
    }
    void download(String url,File destination) throws Exception {
        URI uri=URI.create(url);
        if (!"https".equals(uri.getScheme()) || uri.getUserInfo()!=null || uri.getHost()==null) throw new IOException();
        File temp=File.createTempFile("video",".part",destination.getParentFile());
        HttpsURLConnection c=(HttpsURLConnection)uri.toURL().openConnection();
        c.setUseCaches(false);
        c.setConnectTimeout(12000);
        c.setReadTimeout(18000);
        c.setRequestProperty("Accept-Encoding","identity");
        try {
            if(c.getResponseCode()!=200 || !"https".equals(c.getURL().getProtocol())) throw new IOException();
            total=Long.parseLong(c.getHeaderField("Content-Length"));
            if(!supported(c.getContentType(),total,temp.getUsableSpace())) throw new IOException();
            try(DataInputStream in=new DataInputStream(c.getInputStream()); FileOutputStream out=new FileOutputStream(temp)) {
                byte[] block=new byte[128*1024];
                in.readFully(block,0,12);
                if(!video(block,12)) throw new IOException();
                out.write(block,0,12);
                bytes=12;
                long check=0;
                for(int n;(n=in.read(block))!=-1;) {
                    if(cancelled || Thread.currentThread().isInterrupted() || n>total-bytes) throw new IOException();
                    if(bytes>=check) {
                        if(temp.getUsableSpace()<RESERVE) throw new IOException();
                        check=bytes+4*1024*1024;
                    }
                    out.write(block,0,n);
                    bytes+=n;
                }
            }
            if(cancelled || bytes!=total || destination.exists() || !temp.renameTo(destination)) throw new IOException();
        } finally { c.disconnect(); temp.delete(); }
    }
}
