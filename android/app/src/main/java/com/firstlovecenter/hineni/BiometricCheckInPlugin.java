package com.firstlovecenter.hineni;

import android.content.Context;
import android.content.pm.PackageManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.biometrics.BiometricPrompt;
import android.os.Build;
import android.os.CancellationSignal;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyInfo;
import android.security.keystore.KeyPermanentlyInvalidatedException;
import android.security.keystore.KeyProperties;
import android.security.keystore.StrongBoxUnavailableException;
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
import java.security.KeyFactory;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.UnrecoverableKeyException;
import java.security.spec.ECGenParameterSpec;

/**
 * Fingerprint or face confirmation that the server can verify. The phone's own sensor does the
 * matching (Android's strongest class only), and a match unlocks one signature from a private key
 * that never leaves the secure chip. Adding a face or fingerprint to the phone destroys the key.
 * Web side: src/utils/biometricCheckIn.ts. FLC One's core/Biometrics.kt does the same.
 */
@CapacitorPlugin(name = "BiometricCheckIn")
public class BiometricCheckInPlugin extends Plugin {
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String ALIAS = "hineni.biometric.v1";

    @PluginMethod
    public void isAvailable(PluginCall call) {
        call.resolve(new JSObject().put("available", canAuthenticate()));
    }

    /** { message, title, subtitle, cancel } → { publicKey, signature }. Rejects with code CANCELLED, UNAVAILABLE or FAILED. */
    @PluginMethod
    public void sign(PluginCall call) {
        String message = call.getString("message");
        if (message == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !canAuthenticate()) {
            call.reject("Biometrics unavailable", "UNAVAILABLE");
            return;
        }
        try { // Plugin calls already run off the main thread.
            Signature signature = Signature.getInstance("SHA256withECDSA");
            String publicKey = prepare(signature);
            getActivity().runOnUiThread(() -> prompt(call, signature, publicKey, message.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) { // Keystore errors differ by manufacturer.
            call.reject("Biometrics unavailable", "UNAVAILABLE", e);
        }
    }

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

    /** Readies the registered key, or a new one when there is none or the enrolled biometrics changed. */
    @RequiresApi(Build.VERSION_CODES.P)
    private String prepare(Signature signature) throws Exception {
        KeyStore store = KeyStore.getInstance(KEYSTORE);
        store.load(null);
        boolean ready = false;
        try {
            Key key = store.getKey(ALIAS, null);
            if (key != null) {
                signature.initSign((PrivateKey) key);
                ready = true;
            }
        } catch (KeyPermanentlyInvalidatedException | UnrecoverableKeyException e) {
            // Replaced below.
        }
        if (!ready) {
            store.deleteEntry(ALIAS);
            createKey();
            PrivateKey key = (PrivateKey) store.getKey(ALIAS, null);
            if (!isInSecureHardware(key)) {
                store.deleteEntry(ALIAS);
                throw new GeneralSecurityException("Key is not hardware-backed");
            }
            signature.initSign(key);
        }
        return Base64.encodeToString(store.getCertificate(ALIAS).getPublicKey().getEncoded(), Base64.NO_WRAP);
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private void createKey() throws GeneralSecurityException {
        if (getContext().getPackageManager().hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)) {
            try {
                generate(true);
                return;
            } catch (StrongBoxUnavailableException e) {
                // Fall through to the main secure hardware.
            }
        }
        generate(false);
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private void generate(boolean strongBox) throws GeneralSecurityException {
        KeyGenParameterSpec.Builder spec = new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            // No validity period: every single signature needs its own biometric match.
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
            .setIsStrongBoxBacked(strongBox);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG);
        }
        KeyPairGenerator generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE);
        generator.initialize(spec.build());
        generator.generateKeyPair();
    }

    @SuppressWarnings("deprecation")
    private boolean isInSecureHardware(PrivateKey key) throws GeneralSecurityException {
        KeyInfo info = KeyFactory.getInstance(key.getAlgorithm(), KEYSTORE).getKeySpec(key, KeyInfo.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            int level = info.getSecurityLevel();
            return level != KeyProperties.SECURITY_LEVEL_SOFTWARE && level != KeyProperties.SECURITY_LEVEL_UNKNOWN;
        }
        return info.isInsideSecureHardware();
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private void prompt(PluginCall call, Signature signature, String publicKey, byte[] message) {
        BiometricPrompt.Builder builder = new BiometricPrompt.Builder(getActivity())
            .setTitle(call.getString("title", "Confirm it's you"))
            .setSubtitle(call.getString("subtitle", ""))
            .setNegativeButton(call.getString("cancel", "Cancel"), getActivity().getMainExecutor(),
                (dialog, which) -> call.reject("Cancelled", "CANCELLED"));
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG);
        }
        builder.build().authenticate(
            new BiometricPrompt.CryptoObject(signature), new CancellationSignal(), getActivity().getMainExecutor(),
            new BiometricPrompt.AuthenticationCallback() {
                @Override
                public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult result) {
                    try {
                        signature.update(message);
                        call.resolve(new JSObject()
                            .put("publicKey", publicKey)
                            .put("signature", Base64.encodeToString(signature.sign(), Base64.NO_WRAP)));
                    } catch (GeneralSecurityException e) {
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
    }
}
