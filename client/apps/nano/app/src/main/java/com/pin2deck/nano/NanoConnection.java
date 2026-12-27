package com.pin2deck.nano;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import org.conscrypt.Conscrypt;
import org.json.JSONException;
import org.json.JSONObject;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.Proxy;
import java.nio.charset.Charset;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.concurrent.TimeUnit;

import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

import okhttp3.ConnectionSpec;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.WebSocket;
import okhttp3.WebSocketListener;
import okio.ByteString;

final class NanoConnection {
    interface Observer {
        void onStatus(String message);
        void onAuthenticated(Pairing pairing, String address);
        void onFrame(Bitmap bitmap);
    }

    private final Observer observer;
    private final android.content.Context context;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private volatile Attempt active;
    private volatile boolean running;
    private Pairing pairing;
    private OkHttpClient client;
    private List<String> addresses = Collections.emptyList();
    private int nextAddress;
    private String preferred;
    private int width;
    private int height;
    private float density;
    private int generation;

    NanoConnection(Observer observer, android.content.Context context) {
        this.context = context;
        this.observer = observer;
    }

    void start(Pairing pairing, String preferred) {
        stop();
        this.pairing = pairing;
        this.preferred = preferred;
        try {
            client = pinnedClient(pairing);
        } catch (GeneralSecurityException | LinkageError | RuntimeException error) {
            observer.onStatus(context.getString(R.string.deck_could_not_initialize_a_secure_connection_on_this_device));
            return;
        }
        running = true;
        resetAddresses();
        tryNext();
    }

    private void resetAddresses() {
        LinkedHashSet<String> known = new LinkedHashSet<>();
        if (preferred != null) known.add(preferred);
        known.addAll(pairing.addresses);
        addresses = new ArrayList<>(known);
        nextAddress = 0;
    }

    boolean isAuthenticated() {
        return active != null && active.authenticated;
    }

    void stop() {
        running = false;
        generation++;
        ui.removeCallbacksAndMessages(null);
        Attempt previous = active;
        active = null;
        if (previous != null) previous.cancel();
        OkHttpClient closing = client;
        client = null;
        if (closing != null) {
            closing.connectionPool().evictAll();
            closing.dispatcher().executorService().shutdown();
        }
    }

    void resize(int width, int height, float density) {
        if (width < 100 || height < 100) return;
        this.width = width;
        this.height = height;
        this.density = density;
        Attempt connection = active;
        if (connection != null && connection.authenticated) sendViewport(connection);
    }

    private void sendViewport(Attempt connection) {
        if (width >= 100 && height >= 100) {
            send(connection, "command", object("name", "nano.viewport", "args",
                    object("width", width, "height", height, "density", density,
                            "locale", context.getString(R.string.deck_language))));
        }
    }

    void touch(String phase, float x, float y) {
        Attempt connection = active;
        if (connection != null && connection.authenticated && connection.receivedFrame) {
            send(connection, "command", object("name", "nano.touch", "args",
                    object("phase", phase, "x", x, "y", y)));
        }
    }

    private void tryNext() {
        if (!running) return;
        if (nextAddress >= addresses.size()) {
            observer.onStatus(context.getString(R.string.deck_looking_for_host));
            discover();
            return;
        }
        connect(addresses.get(nextAddress++));
    }

    private void connect(String address) {
        observer.onStatus(context.getString(R.string.deck_connecting_to_host));
        Attempt connection = new Attempt(address);
        active = connection;
        HttpUrl url = new HttpUrl.Builder().scheme("https").host(address).port(pairing.port).build();
        connection.socket = client.newWebSocket(new Request.Builder().url(url).build(), connection);
        ui.postDelayed(connection.deadline, 5000);
    }

    private void discover() {
        Pairing current = pairing;
        int revision = generation;
        new Thread(() -> {
            String found = discoverAddress(current);
            ui.postDelayed(() -> {
                if (!running || revision != generation) return;
                resetAddresses();
                if (found != null) {
                    connect(found);
                } else {
                    tryNext();
                }
            }, found == null ? 2500 : 0);
        }, "Pin2Deck Nano discovery").start();
    }

    private static String discoverAddress(Pairing pairing) {
        Charset ascii = Charset.forName("US-ASCII");
        byte[] probe = ("Pin2Deck:discover:1:" + pairing.hostId).getBytes(ascii);
        byte[] reply = ("Pin2Deck:host:1:" + pairing.hostId).getBytes(ascii);
        try (DatagramSocket socket = new DatagramSocket()) {
            socket.setBroadcast(true);
            socket.setSoTimeout(1000);
            socket.send(new DatagramPacket(probe, probe.length,
                    InetAddress.getByName("255.255.255.255"), pairing.port));
            DatagramPacket packet = new DatagramPacket(new byte[96], 96);
            socket.receive(packet);
            byte[] actual = java.util.Arrays.copyOf(packet.getData(), packet.getLength());
            if (packet.getPort() == pairing.port && MessageDigest.isEqual(reply, actual)) {
                return packet.getAddress().getHostAddress();
            }
        } catch (java.io.IOException ignored) {
            // The QR addresses are retried when broadcast is unavailable.
        }
        return null;
    }

    private void retry(Attempt connection, String error) {
        if (active != connection) return;
        active = null;
        connection.cancel();
        if (!running) return;
        observer.onStatus(error == null ? context.getString(R.string.deck_disconnected_reconnecting) : error);
        if (connection.authenticated) resetAddresses();
        ui.postDelayed(this::tryNext, connection.authenticated ? 2500 : 100);
    }

    private final class Attempt extends WebSocketListener {
        final String address;
        final Runnable deadline = () -> retry(this, context.getString(R.string.deck_waiting_for_host_response));
        final Runnable requestFirstFrame = this::requestViewport;
        WebSocket socket;
        volatile boolean authenticated;
        volatile boolean receivedFrame;
        String notice;
        private Bitmap pending;
        private boolean scheduled;

        Attempt(String address) {
            this.address = address;
        }

        void cancel() {
            ui.removeCallbacks(deadline);
            ui.removeCallbacks(requestFirstFrame);
            if (socket != null) socket.cancel();
            synchronized (this) {
                if (pending != null) pending.recycle();
                pending = null;
            }
        }

        private void requestViewport() {
            if (active != this || receivedFrame) return;
            sendViewport(this);
            ui.postDelayed(requestFirstFrame, 750);
        }

        @Override public void onOpen(WebSocket socket, Response response) {
            ui.post(() -> {
                if (active != this) return;
                String name = (Build.MODEL + " · Nano").trim();
                if (name.length() > 24) name = name.substring(0, 24);
                send(this, "hello", object("role", "nano", "deviceName", name));
            });
        }

        @Override public void onMessage(WebSocket socket, String text) {
            ui.post(() -> {
                if (active != this) return;
                try {
                    JSONObject message = new JSONObject(text);
                    if (message.getInt("version") != 1) throw new JSONException("version");
                    JSONObject payload = message.getJSONObject("payload");
                    switch (message.getString("type")) {
                        case "hello":
                            if (!pairing.hostId.equals(payload.getString("hostId"))) {
                                retry(this, context.getString(R.string.deck_the_host_does_not_match_the_qr_code));
                                return;
                            }
                            send(this, "auth", object("authKey", pairing.key));
                            break;
                        case "auth.ok":
                            String key = payload.optString("mobileKey");
                            if (!key.isEmpty()) {
                                if (!Pairing.validKey(key)) throw new JSONException("key");
                                pairing = pairing.withKey(key);
                            }
                            preferred = address;
                            authenticated = true;
                            observer.onAuthenticated(pairing, address);
                            observer.onStatus(context.getString(R.string.deck_preparing_nano_on_windows));
                            ui.removeCallbacks(deadline);
                            ui.postDelayed(deadline, 20000);
                            requestViewport();
                            break;
                        case "state.update":
                            if ("nano.status".equals(payload.optString("feature"))) {
                                notice = payload.getJSONObject("changes").optString("error");
                            }
                            break;
                    }
                } catch (JSONException error) {
                    retry(this, context.getString(R.string.deck_a_compatible_pin2deck_host_is_required));
                }
            });
        }

        @Override public void onMessage(WebSocket socket, ByteString bytes) {
            if (!authenticated || active != this || bytes.size() > 2 * 1024 * 1024) return;
            byte[] encoded = bytes.toByteArray();
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(encoded, 0, encoded.length, options);
            if (!"image/png".equals(options.outMimeType) || options.outWidth <= 0 ||
                    options.outHeight <= 0 || options.outWidth > 1280 || options.outHeight > 960) {
                return;
            }
            Bitmap frame = BitmapFactory.decodeByteArray(encoded, 0, encoded.length);
            if (frame == null) return;
            synchronized (this) {
                if (active != this) {
                    frame.recycle();
                    return;
                }
                if (pending != null) pending.recycle();
                pending = frame;
                if (scheduled) return;
                scheduled = true;
            }
            ui.post(this::displayFrame);
        }

        private void displayFrame() {
            Bitmap frame;
            synchronized (this) {
                frame = pending;
                pending = null;
                scheduled = false;
            }
            if (frame == null) return;
            if (active != this) {
                frame.recycle();
                return;
            }
            if (!receivedFrame) {
                receivedFrame = true;
                ui.removeCallbacks(deadline);
                ui.removeCallbacks(requestFirstFrame);
            }
            observer.onFrame(frame);
        }

        @Override public void onClosing(WebSocket socket, int code, String reason) {
            ui.post(() -> retry(this, notice));
        }

        @Override public void onFailure(WebSocket socket, Throwable error, Response response) {
            ui.post(() -> retry(this, notice));
        }
    }

    private static void send(Attempt connection, String type, JSONObject payload) {
        connection.socket.send(object("version", 1, "type", type, "payload", payload).toString());
    }

    static JSONObject object(Object... entries) {
        JSONObject value = new JSONObject();
        try {
            for (int i = 0; i < entries.length; i += 2) {
                value.put((String) entries[i], entries[i + 1]);
            }
        } catch (JSONException error) {
            throw new IllegalArgumentException(error);
        }
        return value;
    }

    private static OkHttpClient pinnedClient(Pairing pairing) throws GeneralSecurityException {
        byte[] expected = new byte[32];
        for (int i = 0; i < expected.length; i++) {
            expected[i] = (byte) Integer.parseInt(pairing.fingerprint.substring(2 * i, 2 * i + 2), 16);
        }
        X509TrustManager trust = new X509TrustManager() {
            @Override public void checkServerTrusted(X509Certificate[] chain, String authType)
                    throws CertificateException {
                try {
                    if (chain.length > 0 && MessageDigest.isEqual(expected,
                            MessageDigest.getInstance("SHA-256").digest(chain[0].getEncoded()))) {
                        return;
                    }
                } catch (GeneralSecurityException error) {
                    throw new CertificateException(error);
                }
                throw new CertificateException("Host certificate differs from the pairing QR");
            }

            @Override public void checkClientTrusted(X509Certificate[] chain, String authType)
                    throws CertificateException {
                throw new CertificateException("Server certificate expected");
            }

            @Override public X509Certificate[] getAcceptedIssuers() {
                return new X509Certificate[0];
            }
        };
        // KitKat's platform provider lacks the host's ECDHE/GCM cipher suite.
        SSLContext tls = Build.VERSION.SDK_INT < 21
                ? SSLContext.getInstance("TLS", Conscrypt.newProvider())
                : SSLContext.getInstance("TLS");
        tls.init(null, new TrustManager[] {trust}, null);
        return new OkHttpClient.Builder()
                .sslSocketFactory(tls.getSocketFactory(), trust)
                // LAN addresses can change. The QR pins the exact certificate bytes.
                .hostnameVerifier((host, session) -> true)
                .connectionSpecs(Collections.singletonList(ConnectionSpec.MODERN_TLS))
                .proxy(Proxy.NO_PROXY)
                .followRedirects(false)
                .connectTimeout(4, TimeUnit.SECONDS)
                .readTimeout(4, TimeUnit.SECONDS)
                .pingInterval(6, TimeUnit.SECONDS)
                .build();
    }
}
