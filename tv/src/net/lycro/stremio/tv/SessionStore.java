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
    private static final String ALIAS = "stremio.tv.session";
    private static KeyStore vault() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        return ks;
    }
    static void clear(SharedPreferences prefs) {
        prefs.edit().remove("session").remove("iv").apply();
        try { vault().deleteEntry(ALIAS); } catch (Exception ignored) {}
    }
    static boolean save(SharedPreferences prefs,String token) {
        if (Build.VERSION.SDK_INT < 23) return false;
        try {
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE,generator.generateKey());
            String session = Base64.encodeToString(cipher.doFinal(token.getBytes("UTF-8")),Base64.NO_WRAP);
            prefs.edit().putString("session",session).putString("iv",Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP)).apply();
            return true;
        } catch (Exception e) { clear(prefs); return false; }
    }
    static String load(SharedPreferences prefs) {
        if (!prefs.contains("session") || Build.VERSION.SDK_INT<23) return null;
        try {
            SecretKey key = (SecretKey)vault().getKey(ALIAS,null);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,Base64.decode(prefs.getString("iv",""),Base64.NO_WRAP)));
            return new String(cipher.doFinal(Base64.decode(prefs.getString("session",""),Base64.NO_WRAP)),"UTF-8");
        } catch (Exception e) { clear(prefs); return null; }
    }
}
