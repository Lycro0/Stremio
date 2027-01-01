package net.lycro.stremio.tv;

import java.io.*;
import java.net.*;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;
import static net.lycro.stremio.tv.TVTests.check;

/** Intercept test-process HTTPS in memory. Even a wrong destination must never hit the network. */
final class AccountFlow extends HttpsURLConnection {
    private static final String SOURCE="https://example.test/private/profile/manifest.json?config=demo";
    private final ByteArrayOutputStream out=new ByteArrayOutputStream();
    private static int request;
    private AccountFlow(URL url) { super(url); }
    public void connect() {}
    public void disconnect() {}
    public boolean usingProxy() { return false; }
    public String getCipherSuite() { return null; }
    public java.security.cert.Certificate[] getLocalCertificates() { return null; }
    public java.security.cert.Certificate[] getServerCertificates() { return null; }
    public OutputStream getOutputStream() { return out; }
    public int getResponseCode() { return 200; }
    public InputStream getInputStream() throws IOException {
        check(!getInstanceFollowRedirects() && !getUseCaches());
        check("POST".equals(getRequestMethod()) && "application/json".equals(getRequestProperty("Content-Type")));
        String[] paths={"login","addonCollectionGet","datastoreGet","datastoreGet","datastorePut","logout","addonCollectionGet"};
        check(url.toString().equals("https://api.strem.io/api/"+paths[request]));
        JSONObject payload=new JSONObject(out.toString("UTF-8"));
        if (request!=0) check("sample-key".equals(payload.getString("authKey")) && !payload.has("password"));
        String result;
        switch (request++) {
            case 0:
                check(payload.getString("email").equals("viewer@example.test") && payload.getString("password").equals("test-only"));
                check(payload.getString("type").equals("Login") && !payload.getBoolean("facebook"));
                result="{authKey:'sample-key'}";
                break;
            case 1:
                check(payload.getBoolean("update"));
                result="{addons:[{transportUrl:'"+SOURCE+"',manifest:{name:'Provider',resources:['stream'],types:['series']}}]}";
                break;
            case 2:
                check(payload.getBoolean("all") && payload.getJSONArray("ids").length()==0);
                result="[]";
                break;
            case 3:
                check(!payload.getBoolean("all") && "tt101".equals(payload.getJSONArray("ids").getString(0)));
                result="[{_id:'tt101',type:'series',state:{watched:'preserve-me'}}]";
                break;
            case 4:
                JSONObject change=payload.getJSONArray("changes").getJSONObject(0);
                check(change.getJSONObject("state").getString("watched").equals("preserve-me"));
                check(!change.getBoolean("removed") && !change.getBoolean("temp"));
                result="true";
                break;
            case 5:
                check(payload.getString("type").equals("Logout"));
                result="true";
                break;
            default: return new ByteArrayInputStream("{error:{code:1}}".getBytes("UTF-8"));
        }
        return new ByteArrayInputStream(("{result:"+result+"}").getBytes("UTF-8"));
    }
    static void run() throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> "https".equals(protocol)?new URLStreamHandler() {
            protected URLConnection openConnection(URL url) { return new AccountFlow(url); }
        }:null);
        String key=Account.login("viewer@example.test","test-only");
        check("sample-key".equals(key));
        JSONObject record=Account.addons(key).getJSONObject(0);
        check(Account.streams(record.getJSONObject("manifest"),"series","tt101:2:4"));
        check("https://example.test/private/profile/stream/series/tt101:2:4.json?config=demo".equals(
                Account.endpoint(record.getString("transportUrl"),"stream/series/tt101:2:4")));
        check(Account.library(key,null).length()==0);
        Account.update(key,new JSONObject("{type:'series',id:'tt101'}"),true,null,0,0,Account.stamp());
        Account.logout(key);
        try { Account.addons(key); check(false); } catch (Account.Expired expected) { check(request==7); }
    }
}
