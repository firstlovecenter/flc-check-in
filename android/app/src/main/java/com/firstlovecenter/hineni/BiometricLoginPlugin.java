package com.firstlovecenter.hineni;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.os.Build;
import android.os.CancellationSignal;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import androidx.annotation.RequiresApi;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.Key;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Sign-in with this phone's own fingerprint or face unlock. The sign-in details are encrypted with a
 * key that the phone's secure hardware only releases after a match, and that is destroyed when
 * someone adds a fingerprint or face to the phone. Not related to face check-in.
 * Web side: src/utils/biometricLogin.ts. FLC One's core/BiometricLogin.kt does the same.
 */
@CapacitorPlugin(name = "BiometricLogin")
public class BiometricLoginPlugin extends Plugin {
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String ALIAS = "hineni.login.v1";
    private static final String TRANSFORMATION = "AES/GCM/NoPadding";
    private static final String SAVED = "signIn";

    /** What to do with the unlocked cipher. */
    private interface Use {
        JSObject run(Cipher cipher) throws Exception;
    }

    @PluginMethod
    public void isAvailable(PluginCall call) {
        call.resolve(new JSObject().put("available", canAuthenticate()));
    }

    /** { secret, title, subtitle, cancel }. Rejects with code CANCELLED, UNAVAILABLE or FAILED. */
    @PluginMethod
    public void save(PluginCall call) {
        String secret = call.getString("secret");
        if (secret == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !canAuthenticate()) {
            call.reject("Biometrics unavailable", "UNAVAILABLE");
            return;
        }
        try { // Plugin calls already run off the main thread.
            createKey();
            Cipher cipher = Cipher.getInstance(TRANSFORMATION);
            cipher.init(Cipher.ENCRYPT_MODE, key());
            prompt(call, cipher, unlocked -> {
                byte[] sealed = unlocked.doFinal(secret.getBytes(StandardCharsets.UTF_8));
                settings().edit().putString(SAVED, encode(unlocked.getIV()) + ":" + encode(sealed)).apply();
                return new JSObject();
            });
        } catch (Exception e) { // Keystore errors differ by manufacturer.
            call.reject("Biometrics unavailable", "UNAVAILABLE", e);
        }
    }

    /** { title, subtitle, cancel } → { secret }. Also rejects with CHANGED when nothing usable is saved. */
    @PluginMethod
    public void load(PluginCall call) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !canAuthenticate()) {
            call.reject("Biometrics unavailable", "UNAVAILABLE");
            return;
        }
        String[] saved = settings().getString(SAVED, "").split(":");
        try {
            if (saved.length != 2) throw new GeneralSecurityException("Nothing saved");
            Cipher cipher = Cipher.getInstance(TRANSFORMATION);
            cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, Base64.decode(saved[0], Base64.NO_WRAP)));
            byte[] sealed = Base64.decode(saved[1], Base64.NO_WRAP);
            prompt(call, cipher, unlocked ->
                new JSObject().put("secret", new String(unlocked.doFinal(sealed), StandardCharsets.UTF_8)));
        } catch (GeneralSecurityException e) { // The phone's fingerprints or faces changed.
            settings().edit().remove(SAVED).apply();
            call.reject("Saved sign-in is gone", "CHANGED", e);
        } catch (Exception e) {
            call.reject("Biometrics unavailable", "UNAVAILABLE", e);
        }
    }

    @PluginMethod
    public void clear(PluginCall call) {
        settings().edit().remove(SAVED).apply();
        call.resolve();
    }

    private SharedPreferences settings() {
        return getContext().getSharedPreferences("biometric_login", Context.MODE_PRIVATE);
    }

    private static String encode(byte[] bytes) {
        return Base64.encodeToString(bytes, Base64.NO_WRAP);
    }

    /** Only the phone's strongest class of sensor. */
    @SuppressWarnings("deprecation")
    private boolean canAuthenticate() {
        Context context = getContext();
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false;
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return context.getPackageManager().hasSystemFeature(PackageManager.FEATURE_FINGERPRINT);
        }
        BiometricManager manager = context.getSystemService(BiometricManager.class);
        if (manager == null) return false;
        int result = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
            ? manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            : manager.canAuthenticate();
        return result == BiometricManager.BIOMETRIC_SUCCESS;
    }

    private Key key() throws Exception {
        KeyStore store = KeyStore.getInstance(KEYSTORE);
        store.load(null);
        Key key = store.getKey(ALIAS, null);
        if (key == null) throw new GeneralSecurityException("No key");
        return key;
    }

    private void createKey() throws GeneralSecurityException {
        KeyGenParameterSpec.Builder spec = new KeyGenParameterSpec.Builder(
            ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            // No validity period: every use needs its own match.
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG);
        }
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE);
        generator.init(spec.build());
        generator.generateKey();
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private void prompt(PluginCall call, Cipher cipher, Use use) {
        getActivity().runOnUiThread(() -> {
            BiometricPrompt.Builder builder = new BiometricPrompt.Builder(getActivity())
                .setTitle(call.getString("title", "Confirm it's you"))
                .setSubtitle(call.getString("subtitle", ""))
                .setNegativeButton(call.getString("cancel", "Cancel"), getActivity().getMainExecutor(),
                    (dialog, which) -> call.reject("Cancelled", "CANCELLED"));
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG);
            }
            builder.build().authenticate(
                new BiometricPrompt.CryptoObject(cipher), new CancellationSignal(), getActivity().getMainExecutor(),
                new BiometricPrompt.AuthenticationCallback() {
                    @Override
                    public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult result) {
                        try {
                            call.resolve(use.run(cipher));
                        } catch (Exception e) {
                            call.reject("Biometrics unavailable", "UNAVAILABLE", e);
                        }
                    }

                    @Override
                    public void onAuthenticationError(int errorCode, CharSequence errString) {
                        boolean cancelled = errorCode == BiometricPrompt.BIOMETRIC_ERROR_CANCELED
                            || errorCode == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED;
                        call.reject(cancelled ? "Cancelled" : String.valueOf(errString), cancelled ? "CANCELLED" : "FAILED");
                    }
                });
        });
    }
}
