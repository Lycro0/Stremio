package net.lycro.stremio.tv;

import android.content.SharedPreferences;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import java.security.KeyStore;

/** No passwords or decrypted account add-on manifests are written to disk. */
final class SessionStore {
    private final String alias, data, nonce;
    static final SessionStore ACCOUNT=new SessionStore("session","iv");
    static final SessionStore SOURCE=new SessionStore("source","source-iv");
    static final SessionStore MDB=new SessionStore("mdb","mdb-iv");
    static final SessionStore OMDB=new SessionStore("omdb","omdb-iv");
    SessionStore(String name,String iv) {
        alias="stremio.tv."+name;
        data=name;
        nonce=iv;
    }
    private String alias(SharedPreferences prefs) {
        String id=prefs.getString("viewer","");
        return id.isEmpty()?alias:alias+"."+id;
    }
    private static KeyStore vault() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        return ks;
    }
    void clear(SharedPreferences prefs) {
        prefs.edit().remove(data).remove(nonce).apply();
        try { vault().deleteEntry(alias(prefs)); } catch (Exception ignored) {}
    }
    boolean save(SharedPreferences prefs,String token) {
        if (Build.VERSION.SDK_INT < 23) return false;
        try {
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(alias(prefs),KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE,generator.generateKey());
            String session = Base64.encodeToString(cipher.doFinal(token.getBytes("UTF-8")),Base64.NO_WRAP);
            prefs.edit().putString(data,session).putString(nonce,Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP)).apply();
            return true;
        } catch (Exception e) { clear(prefs); return false; }
    }
    String load(SharedPreferences prefs) {
        if (!prefs.contains(data) || Build.VERSION.SDK_INT<23) return null;
        try {
            SecretKey key = (SecretKey)vault().getKey(alias(prefs),null);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,Base64.decode(prefs.getString(nonce,""),Base64.NO_WRAP)));
            return new String(cipher.doFinal(Base64.decode(prefs.getString(data,""),Base64.NO_WRAP)),"UTF-8");
        } catch (Exception e) { clear(prefs); return null; }
    }
}
