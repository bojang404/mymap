import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.zip.GZIPOutputStream;
import java.util.zip.Inflater;

/**
 * Zero-dependency Java 21 OSM PBF reader that extracts:
 * 1) All OSM place nodes (village/hamlet/town/city/suburb/neighbourhood/quarter)
 *    to `tools/map_packs/.cache/pbf_th_places.json`
 * 2) Per-province detailed offline road routing graphs (motorway..residential + living_street)
 *    for all 76 non-Khon-Kaen provinces into `build_map_packs/th_prov_<pcode>_roads.json.gz`
 *    plus `tools/map_packs/.cache/province_roads_stats.json`.
 */
public class BuildProvinceRoadGraphs {

    static final Map<String, double[]> HIGHWAY_PROFILE = new HashMap<>();
    static {
        HIGHWAY_PROFILE.put("motorway", new double[]{90.0, 0.72});
        HIGHWAY_PROFILE.put("motorway_link", new double[]{60.0, 0.85});
        HIGHWAY_PROFILE.put("trunk", new double[]{85.0, 0.75});
        HIGHWAY_PROFILE.put("trunk_link", new double[]{55.0, 0.85});
        HIGHWAY_PROFILE.put("primary", new double[]{75.0, 0.82});
        HIGHWAY_PROFILE.put("primary_link", new double[]{50.0, 0.90});
        HIGHWAY_PROFILE.put("secondary", new double[]{65.0, 0.92});
        HIGHWAY_PROFILE.put("secondary_link", new double[]{45.0, 0.98});
        HIGHWAY_PROFILE.put("tertiary", new double[]{52.0, 1.00});
        HIGHWAY_PROFILE.put("tertiary_link", new double[]{40.0, 1.05});
        HIGHWAY_PROFILE.put("unclassified", new double[]{38.0, 1.20});
        HIGHWAY_PROFILE.put("residential", new double[]{28.0, 1.35});
        HIGHWAY_PROFILE.put("living_street", new double[]{20.0, 1.50});
    }

    static final Set<String> PLACE_TYPES = Set.of(
        "city", "town", "village", "hamlet", "suburb", "neighbourhood", "quarter"
    );

    static class Province {
        String pcode;
        String region;
        String nameTh;
        String nameEn;
        String fileName;
        double south, west, north, east;
        int southE5, westE5, northE5, eastE5;
    }

    static class WayRec {
        long[] nodeIds;
        byte hwCode;
        byte oneway; // 0=both, 1=fwd, -1=rev
        String name;
        String ref;
    }

    static final String[] HW_LIST = {
        "motorway", "motorway_link", "trunk", "trunk_link",
        "primary", "primary_link", "secondary", "secondary_link",
        "tertiary", "tertiary_link", "unclassified", "residential", "living_street"
    };
    static final Map<String, Byte> HW_CODE = new HashMap<>();
    static {
        for (int i = 0; i < HW_LIST.length; i++) HW_CODE.put(HW_LIST[i], (byte) i);
    }

    // Fast open-addressed hash table mapping OSM nodeId (long) -> packed (lat_e5, lon_e5) in a long
    static class LongLongMap {
        private long[] keys;
        private long[] vals;
        private int mask;
        private int size;

        LongLongMap(int initialCapacityPow2) {
            int cap = 1;
            while (cap < initialCapacityPow2) cap <<= 1;
            keys = new long[cap];
            vals = new long[cap];
            mask = cap - 1;
            Arrays.fill(keys, Long.MIN_VALUE);
        }

        private int hash(long k) {
            k ^= (k >>> 33);
            k *= 0xff51afd7ed558ccdL;
            k ^= (k >>> 33);
            k *= 0xc4ceb9fe1a85ec53L;
            k ^= (k >>> 33);
            return (int) k & mask;
        }

        void addKey(long k) {
            if ((size + 1) * 10 >= keys.length * 7) rehash();
            int idx = hash(k);
            while (true) {
                long cur = keys[idx];
                if (cur == Long.MIN_VALUE) {
                    keys[idx] = k;
                    vals[idx] = Long.MIN_VALUE;
                    size++;
                    return;
                }
                if (cur == k) return;
                idx = (idx + 1) & mask;
            }
        }

        boolean putIfKeyExists(long k, long v) {
            int idx = hash(k);
            while (true) {
                long cur = keys[idx];
                if (cur == Long.MIN_VALUE) return false;
                if (cur == k) {
                    vals[idx] = v;
                    return true;
                }
                idx = (idx + 1) & mask;
            }
        }

        long get(long k) {
            int idx = hash(k);
            while (true) {
                long cur = keys[idx];
                if (cur == Long.MIN_VALUE) return Long.MIN_VALUE;
                if (cur == k) return vals[idx];
                idx = (idx + 1) & mask;
            }
        }

        int size() { return size; }

        private void rehash() {
            long[] oldK = keys;
            long[] oldV = vals;
            int newCap = oldK.length << 1;
            keys = new long[newCap];
            vals = new long[newCap];
            mask = newCap - 1;
            Arrays.fill(keys, Long.MIN_VALUE);
            for (int i = 0; i < oldK.length; i++) {
                if (oldK[i] != Long.MIN_VALUE) {
                    int idx = hash(oldK[i]);
                    while (keys[idx] != Long.MIN_VALUE) idx = (idx + 1) & mask;
                    keys[idx] = oldK[i];
                    vals[idx] = oldV[i];
                }
            }
        }
    }

    static class ProtoReader {
        final byte[] buf;
        int pos;
        final int end;

        ProtoReader(byte[] buf, int start, int end) {
            this.buf = buf;
            this.pos = start;
            this.end = end;
        }

        boolean hasMore() { return pos < end; }

        long readVarint() {
            long result = 0;
            int shift = 0;
            while (pos < end) {
                int b = buf[pos++] & 0xFF;
                result |= (long) (b & 0x7F) << shift;
                if ((b & 0x80) == 0) return result;
                shift += 7;
            }
            return result;
        }

        long readSVarint() {
            long v = readVarint();
            return (v >>> 1) ^ -(v & 1L);
        }

        int readInt() { return (int) readVarint(); }

        void skip(int wireType) {
            switch (wireType) {
                case 0 -> readVarint();
                case 1 -> pos += 8;
                case 2 -> { int len = readInt(); pos += len; }
                case 5 -> pos += 4;
                default -> throw new RuntimeException("Unknown wireType " + wireType);
            }
        }
    }

    static byte[] readBlobData(byte[] blobBytes) throws Exception {
        ProtoReader r = new ProtoReader(blobBytes, 0, blobBytes.length);
        byte[] raw = null;
        byte[] zlibData = null;
        int rawSize = 0;
        while (r.hasMore()) {
            int tag = r.readInt();
            int field = tag >>> 3;
            int wt = tag & 7;
            if (field == 1 && wt == 2) {
                int len = r.readInt();
                raw = Arrays.copyOfRange(r.buf, r.pos, r.pos + len);
                r.pos += len;
            } else if (field == 2 && wt == 0) {
                rawSize = r.readInt();
            } else if (field == 3 && wt == 2) {
                int len = r.readInt();
                zlibData = Arrays.copyOfRange(r.buf, r.pos, r.pos + len);
                r.pos += len;
            } else {
                r.skip(wt);
            }
        }
        if (raw != null) return raw;
        if (zlibData != null) {
            Inflater inf = new Inflater();
            inf.setInput(zlibData);
            byte[] out = new byte[rawSize > 0 ? rawSize : zlibData.length * 4];
            int total = 0;
            while (!inf.finished()) {
                if (total == out.length) out = Arrays.copyOf(out, out.length * 2);
                int n = inf.inflate(out, total, out.length - total);
                if (n == 0 && inf.needsInput()) break;
                total += n;
            }
            inf.end();
            return total == out.length ? out : Arrays.copyOf(out, total);
        }
        return new byte[0];
    }

    static List<String> parseStringTable(byte[] buf, int start, int end) {
        List<String> list = new ArrayList<>();
        ProtoReader r = new ProtoReader(buf, start, end);
        while (r.hasMore()) {
            int tag = r.readInt();
            int field = tag >>> 3;
            int wt = tag & 7;
            if (field == 1 && wt == 2) {
                int len = r.readInt();
                list.add(new String(buf, r.pos, len, StandardCharsets.UTF_8));
                r.pos += len;
            } else {
                r.skip(wt);
            }
        }
        return list;
    }

    static double haversineM(int lat1E5, int lon1E5, int lat2E5, int lon2E5) {
        double lat1 = Math.toRadians(lat1E5 * 1e-5);
        double lat2 = Math.toRadians(lat2E5 * 1e-5);
        double dlat = lat2 - lat1;
        double dlon = Math.toRadians((lon2E5 - lon1E5) * 1e-5);
        double s1 = Math.sin(dlat * 0.5);
        double s2 = Math.sin(dlon * 0.5);
        double a = s1 * s1 + Math.cos(lat1) * Math.cos(lat2) * s2 * s2;
        return 12742000.0 * Math.atan2(Math.sqrt(a), Math.sqrt(Math.max(0.0, 1.0 - a)));
    }

    static String jsonEscape(String s) {
        StringBuilder sb = new StringBuilder(s.length() + 2);
        sb.append('"');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"' -> sb.append("\\\"");
                case '\\' -> sb.append("\\\\");
                case '\b' -> sb.append("\\b");
                case '\f' -> sb.append("\\f");
                case '\n' -> sb.append("\\n");
                case '\r' -> sb.append("\\r");
                case '\t' -> sb.append("\\t");
                default -> {
                    if (c < 0x20) sb.append(String.format("\\u%04x", (int) c));
                    else sb.append(c);
                }
            }
        }
        sb.append('"');
        return sb.toString();
    }

    static List<Province> loadProvinces(Path path) throws Exception {
        String raw = Files.readString(path, StandardCharsets.UTF_8);
        List<Province> out = new ArrayList<>();
        // Simple parser for our known clean JSON array of objects
        int idx = 0;
        while (true) {
            int objStart = raw.indexOf('{', idx);
            if (objStart < 0) break;
            int objEnd = raw.indexOf('}', objStart);
            String obj = raw.substring(objStart, objEnd + 1);
            Province p = new Province();
            p.pcode = extractStr(obj, "pcode");
            p.region = extractStr(obj, "region");
            p.nameTh = extractStr(obj, "name_th");
            p.nameEn = extractStr(obj, "name_en");
            p.fileName = extractStr(obj, "file_name");
            double[] b = extractBounds(obj);
            p.south = b[0]; p.west = b[1]; p.north = b[2]; p.east = b[3];
            p.southE5 = (int) Math.round(b[0] * 1e5);
            p.westE5 = (int) Math.round(b[1] * 1e5);
            p.northE5 = (int) Math.round(b[2] * 1e5);
            p.eastE5 = (int) Math.round(b[3] * 1e5);
            out.add(p);
            idx = objEnd + 1;
        }
        return out;
    }

    static String extractStr(String obj, String key) {
        String pat = "\"" + key + "\"";
        int k = obj.indexOf(pat);
        int colon = obj.indexOf(':', k + pat.length());
        int q1 = obj.indexOf('"', colon + 1);
        int q2 = obj.indexOf('"', q1 + 1);
        return obj.substring(q1 + 1, q2);
    }

    static double[] extractBounds(String obj) {
        int k = obj.indexOf("\"bounds\"");
        int b1 = obj.indexOf('[', k);
        int b2 = obj.indexOf(']', b1);
        String[] parts = obj.substring(b1 + 1, b2).split(",");
        return new double[]{
            Double.parseDouble(parts[0].trim()),
            Double.parseDouble(parts[1].trim()),
            Double.parseDouble(parts[2].trim()),
            Double.parseDouble(parts[3].trim())
        };
    }

    public static void main(String[] args) throws Exception {
        long t0 = System.currentTimeMillis();
        Path repoRoot = Paths.get("d:\\Project\\MyMap");
        Path pbfPath = repoRoot.resolve("tools\\map_packs\\.cache\\sources\\thailand-latest.osm.pbf");
        Path provincesPath = repoRoot.resolve("tools\\map_packs\\.cache\\th_77_provinces.json");
        Path outDir = repoRoot.resolve("build_map_packs");
        Path placesOut = repoRoot.resolve("tools\\map_packs\\.cache\\pbf_th_places.json");
        Path statsOut = repoRoot.resolve("tools\\map_packs\\.cache\\province_roads_stats.json");
        Files.createDirectories(outDir);

        List<Province> provinces = loadProvinces(provincesPath);
        System.out.println("[init] Loaded " + provinces.size() + " provinces from " + provincesPath);

        // PASS 1: Scan all OSMData blocks for drivable Ways
        List<WayRec> ways = new ArrayList<>(1_500_000);
        LongLongMap neededNodes = new LongLongMap(1 << 23); // 8M slots

        System.out.println("[pass1] Scanning ways in " + pbfPath + " ...");
        try (DataInputStream dis = new DataInputStream(new BufferedInputStream(Files.newInputStream(pbfPath), 1 << 20))) {
            while (true) {
                int hdrLen;
                try {
                    hdrLen = dis.readInt();
                } catch (EOFException eof) {
                    break;
                }
                byte[] hdrBytes = dis.readNBytes(hdrLen);
                String blobType = "";
                int dataSize = 0;
                ProtoReader hr = new ProtoReader(hdrBytes, 0, hdrBytes.length);
                while (hr.hasMore()) {
                    int tag = hr.readInt();
                    int field = tag >>> 3;
                    int wt = tag & 7;
                    if (field == 1 && wt == 2) {
                        int l = hr.readInt();
                        blobType = new String(hr.buf, hr.pos, l, StandardCharsets.UTF_8);
                        hr.pos += l;
                    } else if (field == 3 && wt == 0) {
                        dataSize = hr.readInt();
                    } else {
                        hr.skip(wt);
                    }
                }
                byte[] blobBytes = dis.readNBytes(dataSize);
                if (!"OSMData".equals(blobType)) continue;
                byte[] block = readBlobData(blobBytes);
                parseWaysFromBlock(block, ways, neededNodes);
            }
        }
        System.out.printf("[pass1] Found %,d drivable ways referencing %,d unique nodes (%.1fs)%n",
            ways.size(), neededNodes.size(), (System.currentTimeMillis() - t0) / 1000.0);

        // PASS 2: Scan all OSMData blocks for Node coords (neededNodes) + Place nodes
        System.out.println("[pass2] Scanning node coordinates + place nodes ...");
        long t2 = System.currentTimeMillis();
        List<String> placeJsonRows = new ArrayList<>(60_000);
        try (DataInputStream dis = new DataInputStream(new BufferedInputStream(Files.newInputStream(pbfPath), 1 << 20))) {
            while (true) {
                int hdrLen;
                try {
                    hdrLen = dis.readInt();
                } catch (EOFException eof) {
                    break;
                }
                byte[] hdrBytes = dis.readNBytes(hdrLen);
                String blobType = "";
                int dataSize = 0;
                ProtoReader hr = new ProtoReader(hdrBytes, 0, hdrBytes.length);
                while (hr.hasMore()) {
                    int tag = hr.readInt();
                    int field = tag >>> 3;
                    int wt = tag & 7;
                    if (field == 1 && wt == 2) {
                        int l = hr.readInt();
                        blobType = new String(hr.buf, hr.pos, l, StandardCharsets.UTF_8);
                        hr.pos += l;
                    } else if (field == 3 && wt == 0) {
                        dataSize = hr.readInt();
                    } else {
                        hr.skip(wt);
                    }
                }
                byte[] blobBytes = dis.readNBytes(dataSize);
                if (!"OSMData".equals(blobType)) continue;
                byte[] block = readBlobData(blobBytes);
                parseNodesFromBlock(block, neededNodes, placeJsonRows);
            }
        }
        System.out.printf("[pass2] Populated node coords & extracted %,d OSM place nodes (%.1fs)%n",
            placeJsonRows.size(), (System.currentTimeMillis() - t2) / 1000.0);

        // Write pbf_th_places.json
        try (BufferedWriter bw = Files.newBufferedWriter(placesOut, StandardCharsets.UTF_8)) {
            bw.write("[\n");
            for (int i = 0; i < placeJsonRows.size(); i++) {
                if (i > 0) bw.write(",\n");
                bw.write(placeJsonRows.get(i));
            }
            bw.write("\n]\n");
        }
        System.out.println("[pass2] Wrote " + placesOut);

        // PASS 3: Assign ways to provinces by bbox overlap and build contracted road graphs
        System.out.println("[pass3] Building per-province detailed road graphs ...");
        long t3 = System.currentTimeMillis();
        @SuppressWarnings("unchecked")
        List<WayRec>[] provWays = new ArrayList[provinces.size()];
        for (int i = 0; i < provinces.size(); i++) provWays[i] = new ArrayList<>();

        for (WayRec w : ways) {
            int minLat = Integer.MAX_VALUE, maxLat = Integer.MIN_VALUE;
            int minLon = Integer.MAX_VALUE, maxLon = Integer.MIN_VALUE;
            boolean hasAny = false;
            for (long nid : w.nodeIds) {
                long packed = neededNodes.get(nid);
                if (packed == Long.MIN_VALUE) continue;
                int lat = (int) (packed >> 32);
                int lon = (int) packed;
                if (lat < minLat) minLat = lat;
                if (lat > maxLat) maxLat = lat;
                if (lon < minLon) minLon = lon;
                if (lon > maxLon) maxLon = lon;
                hasAny = true;
            }
            if (!hasAny) continue;
            for (int pi = 0; pi < provinces.size(); pi++) {
                Province p = provinces.get(pi);
                if ("TH40".equals(p.pcode)) continue; // Already have kk_province_roads.json.gz
                if (maxLat >= p.southE5 && minLat <= p.northE5 && maxLon >= p.westE5 && minLon <= p.eastE5) {
                    provWays[pi].add(w);
                }
            }
        }

        List<String> statsJson = new ArrayList<>();
        long totalGzBytes = 0;
        int builtCount = 0;

        for (int pi = 0; pi < provinces.size(); pi++) {
            Province p = provinces.get(pi);
            Path outFile = outDir.resolve(p.fileName);
            if ("TH40".equals(p.pcode)) {
                long existingLen = Files.exists(outFile) ? Files.size(outFile) : 5_760_000L;
                statsJson.add(String.format(Locale.US,
                    "{\"pcode\":%s,\"region\":%s,\"name_th\":%s,\"name_en\":%s,\"file_name\":%s,\"size_bytes\":%d,\"bounds\":[%.4f,%.4f,%.4f,%.4f]}",
                    jsonEscape(p.pcode), jsonEscape(p.region), jsonEscape(p.nameTh), jsonEscape(p.nameEn),
                    jsonEscape(p.fileName), existingLen, p.south, p.west, p.north, p.east));
                continue;
            }
            int[] counts = buildSingleProvinceGraph(p, provWays[pi], neededNodes, outFile);
            long gzLen = Files.size(outFile);
            totalGzBytes += gzLen;
            builtCount++;
            statsJson.add(String.format(Locale.US,
                "{\"pcode\":%s,\"region\":%s,\"name_th\":%s,\"name_en\":%s,\"file_name\":%s,\"size_bytes\":%d,\"nodes\":%d,\"edges\":%d,\"bounds\":[%.4f,%.4f,%.4f,%.4f]}",
                jsonEscape(p.pcode), jsonEscape(p.region), jsonEscape(p.nameTh), jsonEscape(p.nameEn),
                jsonEscape(p.fileName), gzLen, counts[0], counts[1], p.south, p.west, p.north, p.east));
            if (builtCount % 10 == 0 || builtCount == 76) {
                System.out.printf("  [%d/76] %s (%s): %,d nodes, %,d edges, %.2f MB%n",
                    builtCount, p.pcode, p.nameEn, counts[0], counts[1], gzLen / (1024.0 * 1024.0));
            }
            // Free way list early
            provWays[pi] = null;
        }

        try (BufferedWriter bw = Files.newBufferedWriter(statsOut, StandardCharsets.UTF_8)) {
            bw.write("[\n");
            for (int i = 0; i < statsJson.size(); i++) {
                if (i > 0) bw.write(",\n");
                bw.write(statsJson.get(i));
            }
            bw.write("\n]\n");
        }
        System.out.printf("[done] Built %d province road graphs (total %.1f MB gz) in %.1fs (total %.1fs)%n",
            builtCount, totalGzBytes / (1024.0 * 1024.0),
            (System.currentTimeMillis() - t3) / 1000.0,
            (System.currentTimeMillis() - t0) / 1000.0);
    }

    static int[] buildSingleProvinceGraph(Province p, List<WayRec> pWays, LongLongMap nodeMap, Path outGz) throws Exception {
        // Count node usage to find true junctions & endpoints
        Map<Long, Integer> usage = new HashMap<>(pWays.size() * 2);
        for (WayRec w : pWays) {
            long[] nds = w.nodeIds;
            if (nds.length < 2) continue;
            usage.merge(nds[0], 2, Integer::sum);
            usage.merge(nds[nds.length - 1], 2, Integer::sum);
            for (int i = 1; i < nds.length - 1; i++) {
                usage.merge(nds[i], 1, Integer::sum);
            }
        }

        Map<Long, Integer> junctionIdx = new HashMap<>(usage.size() / 2);
        List<int[]> nodesOut = new ArrayList<>();
        List<String> roadNames = new ArrayList<>();
        Map<String, Integer> nameIdx = new HashMap<>();
        roadNames.add(""); nameIdx.put("", 0);

        List<String> roadRefs = new ArrayList<>();
        Map<String, Integer> refIdx = new HashMap<>();
        roadRefs.add(""); refIdx.put("", 0);

        StringBuilder edgesSb = new StringBuilder(pWays.size() * 48);
        int edgeCount = 0;

        for (WayRec w : pWays) {
            double[] prof = HIGHWAY_PROFILE.get(HW_LIST[w.hwCode]);
            double speedMps = prof[0] / 3.6;
            double costMult = prof[1];

            int nId = nameIdx.computeIfAbsent(w.name, k -> {
                int idx = roadNames.size();
                roadNames.add(k);
                return idx;
            });
            int rId = refIdx.computeIfAbsent(w.ref, k -> {
                int idx = roadRefs.size();
                roadRefs.add(k);
                return idx;
            });

            // Filter to valid nodes present in nodeMap
            long[] rawNds = w.nodeIds;
            int validLen = 0;
            long[] nds = new long[rawNds.length];
            long[] coords = new long[rawNds.length];
            for (long nid : rawNds) {
                long c = nodeMap.get(nid);
                if (c != Long.MIN_VALUE) {
                    nds[validLen] = nid;
                    coords[validLen] = c;
                    validLen++;
                }
            }
            if (validLen < 2) continue;

            int segStart = 0;
            for (int i = 1; i < validLen; i++) {
                if (i == validLen - 1 || usage.getOrDefault(nds[i], 0) >= 2) {
                    int segLen = i - segStart + 1;
                    int s0 = segStart;
                    segStart = i;
                    if (segLen < 2 || nds[s0] == nds[i]) continue;

                    double distM = 0.0;
                    for (int k = s0; k < i; k++) {
                        int la1 = (int) (coords[k] >> 32), lo1 = (int) coords[k];
                        int la2 = (int) (coords[k + 1] >> 32), lo2 = (int) coords[k + 1];
                        distM += haversineM(la1, lo1, la2, lo2);
                    }
                    if (distM < 1.0) continue;

                    double durS = distM / speedMps;
                    double costS = durS * costMult;

                    // Intermediate shape points (thinning < 25m)
                    List<Integer> shape = null;
                    if (segLen > 2) {
                        int prevLat = (int) (coords[s0] >> 32);
                        int prevLon = (int) coords[s0];
                        for (int k = s0 + 1; k < i; k++) {
                            int curLat = (int) (coords[k] >> 32);
                            int curLon = (int) coords[k];
                            if (haversineM(prevLat, prevLon, curLat, curLon) >= 25.0) {
                                if (shape == null) shape = new ArrayList<>();
                                shape.add(curLat);
                                shape.add(curLon);
                                prevLat = curLat;
                                prevLon = curLon;
                            }
                        }
                    }

                    int u = getJunctionIndex(nds[s0], coords[s0], junctionIdx, nodesOut);
                    int v = getJunctionIndex(nds[i], coords[i], junctionIdx, nodesOut);
                    int owFlag;
                    if (w.oneway == -1) {
                        int tmp = u; u = v; v = tmp;
                        owFlag = 1;
                        if (shape != null && shape.size() > 2) {
                            List<Integer> rev = new ArrayList<>(shape.size());
                            for (int pi = shape.size() - 2; pi >= 0; pi -= 2) {
                                rev.add(shape.get(pi));
                                rev.add(shape.get(pi + 1));
                            }
                            shape = rev;
                        }
                    } else {
                        owFlag = w.oneway;
                    }

                    if (edgeCount > 0) edgesSb.append(',');
                    edgesSb.append('[').append(u).append(',').append(v).append(',')
                        .append(Math.round(distM)).append(',')
                        .append(Math.max(1L, Math.round(durS * 10.0))).append(',')
                        .append(Math.max(1L, Math.round(costS * 10.0))).append(',')
                        .append(nId).append(',').append(rId).append(',').append(owFlag).append(",[");
                    if (shape != null) {
                        for (int si = 0; si < shape.size(); si++) {
                            if (si > 0) edgesSb.append(',');
                            edgesSb.append(shape.get(si));
                        }
                    }
                    edgesSb.append("]]");
                    edgeCount++;
                }
            }
        }

        try (OutputStream fos = new BufferedOutputStream(Files.newOutputStream(outGz), 1 << 16);
             GZIPOutputStream gzos = new GZIPOutputStream(fos) {{ def.setLevel(9); }};
             BufferedWriter bw = new BufferedWriter(new OutputStreamWriter(gzos, StandardCharsets.UTF_8), 1 << 16)) {
            bw.write(String.format(Locale.US, "{\"bounds\":[%.4f,%.4f,%.4f,%.4f],\"names\":[",
                p.south, p.west, p.north, p.east));
            for (int i = 0; i < roadNames.size(); i++) {
                if (i > 0) bw.write(',');
                bw.write(jsonEscape(roadNames.get(i)));
            }
            bw.write("],\"refs\":[");
            for (int i = 0; i < roadRefs.size(); i++) {
                if (i > 0) bw.write(',');
                bw.write(jsonEscape(roadRefs.get(i)));
            }
            bw.write("],\"nodes\":[");
            for (int i = 0; i < nodesOut.size(); i++) {
                if (i > 0) bw.write(',');
                int[] ll = nodesOut.get(i);
                bw.write('['); bw.write(Integer.toString(ll[0])); bw.write(','); bw.write(Integer.toString(ll[1])); bw.write(']');
            }
            bw.write("],\"edges\":[");
            bw.write(edgesSb.toString());
            bw.write("]}");
        }
        return new int[]{nodesOut.size(), edgeCount};
    }

    static int getJunctionIndex(long osmId, long packedCoord, Map<Long, Integer> map, List<int[]> nodesOut) {
        Integer idx = map.get(osmId);
        if (idx != null) return idx;
        int n = nodesOut.size();
        map.put(osmId, n);
        nodesOut.add(new int[]{(int) (packedCoord >> 32), (int) packedCoord});
        return n;
    }

    static void parseWaysFromBlock(byte[] block, List<WayRec> waysOut, LongLongMap neededNodes) {
        List<String> strings = null;
        List<int[]> groupRanges = new ArrayList<>();
        ProtoReader r = new ProtoReader(block, 0, block.length);
        while (r.hasMore()) {
            int tag = r.readInt();
            int field = tag >>> 3;
            int wt = tag & 7;
            if (field == 1 && wt == 2) {
                int len = r.readInt();
                strings = parseStringTable(block, r.pos, r.pos + len);
                r.pos += len;
            } else if (field == 2 && wt == 2) {
                int len = r.readInt();
                groupRanges.add(new int[]{r.pos, r.pos + len});
                r.pos += len;
            } else {
                r.skip(wt);
            }
        }
        if (strings == null) return;
        for (int[] gr : groupRanges) {
            ProtoReader grp = new ProtoReader(block, gr[0], gr[1]);
            while (grp.hasMore()) {
                int tag = grp.readInt();
                int field = tag >>> 3;
                int wt = tag & 7;
                if (field == 3 && wt == 2) { // Way
                    int len = grp.readInt();
                    parseSingleWay(block, grp.pos, grp.pos + len, strings, waysOut, neededNodes);
                    grp.pos += len;
                } else {
                    grp.skip(wt);
                }
            }
        }
    }

    static void parseSingleWay(byte[] buf, int start, int end, List<String> strings,
                               List<WayRec> waysOut, LongLongMap neededNodes) {
        ProtoReader r = new ProtoReader(buf, start, end);
        int keysStart = -1, keysEnd = -1;
        int valsStart = -1, valsEnd = -1;
        int refsStart = -1, refsEnd = -1;
        while (r.hasMore()) {
            int tag = r.readInt();
            int field = tag >>> 3;
            int wt = tag & 7;
            if (field == 2 && wt == 2) {
                int len = r.readInt();
                keysStart = r.pos; keysEnd = r.pos + len;
                r.pos += len;
            } else if (field == 3 && wt == 2) {
                int len = r.readInt();
                valsStart = r.pos; valsEnd = r.pos + len;
                r.pos += len;
            } else if (field == 8 && wt == 2) {
                int len = r.readInt();
                refsStart = r.pos; refsEnd = r.pos + len;
                r.pos += len;
            } else {
                r.skip(wt);
            }
        }
        if (keysStart < 0 || valsStart < 0 || refsStart < 0) return;

        String hw = null;
        String nameTh = null;
        String name = null;
        String ref = null;
        String oneway = null;
        ProtoReader kr = new ProtoReader(buf, keysStart, keysEnd);
        ProtoReader vr = new ProtoReader(buf, valsStart, valsEnd);
        while (kr.hasMore() && vr.hasMore()) {
            int k = kr.readInt();
            int v = vr.readInt();
            if (k >= strings.size() || v >= strings.size()) continue;
            String ks = strings.get(k);
            switch (ks) {
                case "highway" -> hw = strings.get(v);
                case "name:th" -> nameTh = strings.get(v);
                case "name" -> name = strings.get(v);
                case "ref" -> ref = strings.get(v);
                case "oneway" -> oneway = strings.get(v);
                default -> {}
            }
        }
        if (hw == null) return;
        Byte hwCode = HW_CODE.get(hw.trim().toLowerCase(Locale.ROOT));
        if (hwCode == null) return;

        // Decode delta-coded refs
        ProtoReader rr = new ProtoReader(buf, refsStart, refsEnd);
        long[] tmp = new long[16];
        int cnt = 0;
        long cur = 0;
        while (rr.hasMore()) {
            cur += rr.readSVarint();
            if (cnt == tmp.length) tmp = Arrays.copyOf(tmp, tmp.length * 2);
            tmp[cnt++] = cur;
        }
        if (cnt < 2) return;

        WayRec rec = new WayRec();
        rec.nodeIds = Arrays.copyOf(tmp, cnt);
        rec.hwCode = hwCode;
        String ow = oneway == null ? "" : oneway.trim().toLowerCase(Locale.ROOT);
        rec.oneway = (byte) (("yes".equals(ow) || "1".equals(ow) || "true".equals(ow)) ? 1 : ("-1".equals(ow) ? -1 : 0));
        rec.name = (nameTh != null && !nameTh.isBlank()) ? nameTh.trim() : (name != null ? name.trim() : "");
        rec.ref = ref != null ? ref.trim() : "";
        waysOut.add(rec);
        for (int i = 0; i < cnt; i++) neededNodes.addKey(rec.nodeIds[i]);
    }

    static void parseNodesFromBlock(byte[] block, LongLongMap neededNodes, List<String> placeJsonRows) {
        List<String> strings = null;
        List<int[]> groupRanges = new ArrayList<>();
        int granularity = 100;
        long latOffset = 0;
        long lonOffset = 0;
        ProtoReader r = new ProtoReader(block, 0, block.length);
        while (r.hasMore()) {
            int tag = r.readInt();
            int field = tag >>> 3;
            int wt = tag & 7;
            if (field == 1 && wt == 2) {
                int len = r.readInt();
                strings = parseStringTable(block, r.pos, r.pos + len);
                r.pos += len;
            } else if (field == 2 && wt == 2) {
                int len = r.readInt();
                groupRanges.add(new int[]{r.pos, r.pos + len});
                r.pos += len;
            } else if (field == 17 && wt == 0) {
                granularity = r.readInt();
            } else if (field == 19 && wt == 0) {
                latOffset = r.readVarint();
            } else if (field == 20 && wt == 0) {
                lonOffset = r.readVarint();
            } else {
                r.skip(wt);
            }
        }
        if (strings == null) return;
        for (int[] gr : groupRanges) {
            ProtoReader grp = new ProtoReader(block, gr[0], gr[1]);
            while (grp.hasMore()) {
                int tag = grp.readInt();
                int field = tag >>> 3;
                int wt = tag & 7;
                if (field == 2 && wt == 2) { // DenseNodes
                    int len = grp.readInt();
                    parseDenseNodes(block, grp.pos, grp.pos + len, strings, granularity, latOffset, lonOffset, neededNodes, placeJsonRows);
                    grp.pos += len;
                } else {
                    grp.skip(wt);
                }
            }
        }
    }

    static void parseDenseNodes(byte[] buf, int start, int end, List<String> strings,
                                int granularity, long latOffset, long lonOffset,
                                LongLongMap neededNodes, List<String> placeJsonRows) {
        ProtoReader r = new ProtoReader(buf, start, end);
        int idS = -1, idE = -1, latS = -1, latE = -1, lonS = -1, lonE = -1, kvS = -1, kvE = -1;
        while (r.hasMore()) {
            int tag = r.readInt();
            int field = tag >>> 3;
            int wt = tag & 7;
            if (field == 1 && wt == 2) { int l = r.readInt(); idS = r.pos; idE = r.pos + l; r.pos += l; }
            else if (field == 8 && wt == 2) { int l = r.readInt(); latS = r.pos; latE = r.pos + l; r.pos += l; }
            else if (field == 9 && wt == 2) { int l = r.readInt(); lonS = r.pos; lonE = r.pos + l; r.pos += l; }
            else if (field == 10 && wt == 2) { int l = r.readInt(); kvS = r.pos; kvE = r.pos + l; r.pos += l; }
            else r.skip(wt);
        }
        if (idS < 0 || latS < 0 || lonS < 0) return;

        ProtoReader ir = new ProtoReader(buf, idS, idE);
        ProtoReader lar = new ProtoReader(buf, latS, latE);
        ProtoReader lor = new ProtoReader(buf, lonS, lonE);
        ProtoReader kvr = kvS >= 0 ? new ProtoReader(buf, kvS, kvE) : null;

        long id = 0, rawLat = 0, rawLon = 0;
        while (ir.hasMore() && lar.hasMore() && lor.hasMore()) {
            id += ir.readSVarint();
            rawLat += lar.readSVarint();
            rawLon += lor.readSVarint();

            double lat = 1e-9 * (latOffset + (long) granularity * rawLat);
            double lon = 1e-9 * (lonOffset + (long) granularity * rawLon);
            int latE5 = (int) Math.round(lat * 1e5);
            int lonE5 = (int) Math.round(lon * 1e5);
            long packed = (((long) latE5) << 32) | (lonE5 & 0xFFFFFFFFL);
            neededNodes.putIfKeyExists(id, packed);

            if (kvr != null && kvr.hasMore()) {
                String place = null, nameTh = null, name = null, nameEn = null, moo = null;
                while (kvr.hasMore()) {
                    int k = kvr.readInt();
                    if (k == 0) break;
                    int v = kvr.readInt();
                    if (k >= strings.size() || v >= strings.size()) continue;
                    String ks = strings.get(k);
                    switch (ks) {
                        case "place" -> place = strings.get(v);
                        case "name:th" -> nameTh = strings.get(v);
                        case "name" -> name = strings.get(v);
                        case "name:en" -> nameEn = strings.get(v);
                        case "addr:hamlet", "moo", "ref:dopa" -> { if (moo == null) moo = strings.get(v); }
                        default -> {}
                    }
                }
                if (place != null && PLACE_TYPES.contains(place)) {
                    String bestName = (nameTh != null && !nameTh.isBlank()) ? nameTh.trim()
                        : (name != null && !name.isBlank() ? name.trim() : "");
                    if (!bestName.isEmpty()) {
                        placeJsonRows.add(String.format(Locale.US,
                            "{\"id\":\"osm_%d\",\"name\":%s,\"name_en\":%s,\"place_type\":%s,\"lat\":%.6f,\"lng\":%.6f}",
                            id,
                            jsonEscape(bestName),
                            jsonEscape(nameEn != null ? nameEn.trim() : ""),
                            jsonEscape(place),
                            lat, lon));
                    }
                }
            }
        }
    }
}
