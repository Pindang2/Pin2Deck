package com.pin2deck.adb;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import java.io.ByteArrayOutputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;

// One foreground recipient. No invitation in intents, files, shell arguments or replies.
public final class PairingProvider extends ContentProvider {
    public interface Receiver { void receive(String request, String payload); }
    private static volatile Receiver receiver;
    private static volatile String result = "";

    public static void listen(Receiver target) { receiver = target; }
    public static void remove(Receiver target) {
        if (receiver == target) receiver = null;
    }
    public static void finish(String request, boolean connected) {
        if (result.equals(request + "_pending"))
            result = request + (connected ? "_connected" : "_failed");
    }

    private static void checkShell() {
        int uid = Binder.getCallingUid();
        if (uid != 2000 && uid != 0) throw new SecurityException("ADB only");
    }

    @Override public boolean onCreate() { return true; }

    @Override public Bundle call(String method, String arg, Bundle extras) {
        checkShell();
        Bundle data = new Bundle();
        if ("status".equals(method)) {
            data.putString("state", result);
            data.putString("receiver", receiver == null ? "inactive" : "pin2deck_ready");
        }
        return data;
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        checkShell();
        Receiver target = receiver;
        String request = uri.getLastPathSegment();
        if (target == null || !mode.startsWith("w") || request == null ||
                !request.matches("[a-f0-9]{32}") || !("/pair/" + request).equals(uri.getPath()))
            throw new FileNotFoundException("No active receiver");
        try {
            ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
            result = request + "_pending";
            new Thread(() -> {
                try (InputStream input = new ParcelFileDescriptor.AutoCloseInputStream(pipe[0])) {
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    byte[] buffer = new byte[1024];
                    int count;
                    while ((count = input.read(buffer)) != -1) {
                        if (bytes.size() + count > 16384) throw new IOException();
                        bytes.write(buffer, 0, count);
                    }
                    String payload = bytes.toString("UTF-8");
                    new Handler(Looper.getMainLooper()).post(() -> {
                        if (receiver == target && result.equals(request + "_pending"))
                            target.receive(request, payload);
                        else finish(request, false);
                    });
                } catch (IOException error) { finish(request, false); }
            }, "Pin2Deck-ADB").start();
            return pipe[1];
        } catch (IOException error) {
            throw new FileNotFoundException("Pipe unavailable");
        }
    }

    @Override public Cursor query(Uri u, String[] p, String s, String[] a, String o) { return null; }
    @Override public String getType(Uri u) { return null; }
    @Override public Uri insert(Uri u, ContentValues v) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri u, String s, String[] a) { throw new UnsupportedOperationException(); }
}
