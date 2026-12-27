package com.pin2deck.nano;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

final class Pairing {
    final String hostId;
    final String key;
    final String fingerprint;
    final int port;
    final List<String> addresses;

    private Pairing(String hostId, String key, String fingerprint, int port, List<String> addresses) {
        this.hostId = hostId;
        this.key = key;
        this.fingerprint = fingerprint;
        this.port = port;
        this.addresses = addresses;
    }

    static Pairing parse(String text) throws JSONException {
        if (text == null || text.length() > 4096) throw new JSONException("Invalid pairing");
        JSONObject json = new JSONObject(text);
        int port = json.getInt("port");
        String id = json.getString("hostId");
        String key = json.getString("authKey");
        String fingerprint = json.getString("certificateSha256");
        if (json.getInt("version") != 1 || port < 1 || port > 65535 ||
                !id.matches("[0-9a-f]{32}") || !validKey(key) ||
                !fingerprint.matches("[0-9a-f]{64}")) {
            throw new JSONException("Invalid pairing");
        }
        JSONArray candidates = json.getJSONArray("addresses");
        LinkedHashSet<String> addresses = new LinkedHashSet<>();
        for (int i = 0; i < candidates.length() && i < 32; i++) {
            String raw = candidates.getString(i);
            if (!(raw.matches("[0-9.]+") || (raw.contains(":") && raw.matches("[0-9a-fA-F:.]+")))) {
                continue;
            }
            try {
                InetAddress address = InetAddress.getByName(raw);
                if (!address.isLoopbackAddress() && !address.isAnyLocalAddress() &&
                        !address.isMulticastAddress() && !address.isLinkLocalAddress()) {
                    addresses.add(address.getHostAddress());
                }
            } catch (UnknownHostException ignored) {
                // The same QR can also contain the PC's offline interfaces.
            }
        }
        if (addresses.isEmpty()) throw new JSONException("No LAN address");
        return new Pairing(id, key, fingerprint, port, new ArrayList<>(addresses));
    }

    static boolean validKey(String key) {
        return key.matches("[A-Za-z0-9_-]{43}");
    }

    Pairing withKey(String newKey) {
        return new Pairing(hostId, newKey, fingerprint, port, addresses);
    }

    String encode() {
        return NanoConnection.object(
                "version", 1, "hostId", hostId, "authKey", key,
                "certificateSha256", fingerprint, "port", port,
                "addresses", new JSONArray(addresses)
        ).toString();
    }
}
