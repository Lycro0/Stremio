package net.lycro.stremio.tv;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import java.io.*;
import java.net.URI;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONArray;
import org.json.JSONObject;

final class Updates {
    final String version, digest, url;
    final int size;
    private Updates(String tag, String asset, String sha, int bytes) {
        version = tag.substring(1);
        digest = sha;
        size = bytes;
        url = "https://github.com/Lycro0/Stremio/releases/download/"+tag+"/"+asset;
    }
    static boolean newer(String incoming,String installed) {
        String pattern = "(0|[1-9][0-9]{0,7})(\\.(0|[1-9][0-9]{0,7})){2}";
        if (!incoming.matches(pattern) || !installed.matches(pattern)) return false;
        String[] a=incoming.split("\\."), b=installed.split("\\.");
        for (int i=0;i<3;i++) {
            int cmp=Integer.compare(Integer.parseInt(a[i]),Integer.parseInt(b[i]));
            if (cmp!=0) return cmp>0;
        }
        return false;
    }
    static Updates select(JSONObject release,String installed) throws Exception {
        String tag = release.getString("tag_name");
        if (!tag.startsWith("v") || release.getBoolean("draft") || release.getBoolean("prerelease") ||
                !newer(tag.substring(1),installed)) return null;
        String name = "Stremio-TV-"+tag.substring(1)+".apk";
        JSONArray assets=release.getJSONArray("assets");
        for (int i=0;i<assets.length();i++) {
            JSONObject file=assets.getJSONObject(i);
            if (!name.equals(file.optString("name")) || !"uploaded".equals(file.optString("state"))) continue;
            long size=file.getLong("size");
            String digest=file.optString("digest");
            if (size>0 && size<=134217728 && digest.matches("sha256:[0-9a-f]{64}"))
                return new Updates(tag,name,digest.substring(7),(int)size);
        }
        throw new IOException();
    }
    static Updates check(Context context) throws Exception {
        PackageInfo installed=context.getPackageManager().getPackageInfo(context.getPackageName(),0);
        return select(Catalog.json("https://api.github.com/repos/Lycro0/Stremio/releases/latest"),installed.versionName);
    }
    @SuppressWarnings("deprecation")
    void download(Context context) throws Exception {
        File tmp=File.createTempFile("upgrade",".apk",context.getCacheDir());
        HttpsURLConnection connection=(HttpsURLConnection)URI.create(url).toURL().openConnection();
        connection.setConnectTimeout(12000);
        connection.setReadTimeout(30000);
        try {
            if (connection.getResponseCode()!=200 || !"https".equals(connection.getURL().getProtocol())) throw new IOException();
            MessageDigest sha=MessageDigest.getInstance("SHA-256");
            int length=0;
            try (InputStream in=connection.getInputStream(); OutputStream out=new FileOutputStream(tmp)) {
                byte[] block=new byte[65536];
                for(int n;(n=in.read(block))!=-1;) {
                    if ((length+=n)>size || Thread.currentThread().isInterrupted()) throw new IOException();
                    sha.update(block,0,n);
                    out.write(block,0,n);
                }
            }
            StringBuilder hex=new StringBuilder();
            for (byte b:sha.digest()) hex.append(String.format(Locale.US,"%02x",b & 255));
            if (length!=size || !digest.equals(hex.toString())) throw new IOException();
            PackageManager pm=context.getPackageManager();
            PackageInfo local=pm.getPackageInfo(context.getPackageName(),PackageManager.GET_SIGNATURES);
            PackageInfo file=pm.getPackageArchiveInfo(tmp.getAbsolutePath(),PackageManager.GET_SIGNATURES);
            if (file==null || !local.packageName.equals(file.packageName) || file.versionCode<=local.versionCode ||
                    !version.equals(file.versionName) || file.signatures==null || file.signatures.length==0 ||
                    !Arrays.equals(local.signatures,file.signatures)) throw new IOException();
            if (!tmp.renameTo(new File(context.getCacheDir(),"upgrade.apk"))) throw new IOException();
        } finally {
            connection.disconnect();
            tmp.delete();
        }
    }
    static Intent installer(Context context) {
        Uri uri=Uri.parse("content://"+context.getPackageName()+".updates/upgrade.apk");
        return new Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
    }
}
