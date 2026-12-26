import Foundation

/// Caramel-2 (Apache-2.0, by Cloudy): a 1.1B text-to-speech model that runs on Apple silicon with MLX. Ambient sets it
/// up from its GitHub repository and Hugging Face, each pinned to a fixed revision, in a folder of its own, and talks
/// to it through a small Python helper that keeps the model loaded.
public enum Caramel {
    public struct Voice: Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
    }

    public static let voices = [
        Voice(id: "caramel-2-female", name: "Female"),
        Voice(id: "caramel-2-male", name: "Male"),
    ]
    public static let defaultVoice = voices[0].id

    /// The tones caramel.py knows, in its order.
    public static let tones = ["normal", "thinking", "happy", "excited", "serious", "shout"]
    public static let defaultTone = "normal"

    public static let repository = "https://github.com/naklecha/caramel-2.git"
    public static let commit = "f44268ee688ffb1d857c65905e0e35a5e5dd30f8"
    public static let weightsRepository = "naklecha/caramel-2"
    public static let weightsRevision = "c9d3330b16626cbbf49339387c67386326aed792"
    public static let weightFiles = ["config.json", "tokenizer.json", "model.safetensors", "vocoder.safetensors",
                                    "voices.safetensors"]
    public static let folderName = "caramel-2"
    /// Replaces the scipy caramel-2 pins, which doesn't load on macOS 27.
    public static let scipyVersion = "1.18.1"
    /// About 2.4 GB of model plus the Python environment.
    public static let diskNeeded = "≈4 GB"
    public static let minimumMacOS = 14

    /// Where its Python lives inside the folder.
    public static func python(in folder: URL) -> URL {
        folder.appendingPathComponent(".venv/bin/python")
    }

    /// Ready to speak: the code, its Python and every weight file are there.
    public static func isInstalled(at folder: URL, fileManager fm: FileManager = .default) -> Bool {
        fm.isExecutableFile(atPath: python(in: folder).path)
            && fm.fileExists(atPath: folder.appendingPathComponent("caramel.py").path)
            && weightFiles.allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent("weights/\($0)").path) }
    }

    /// The tone the user picked, or `normal` for one Caramel-2 doesn't know.
    public static func tone(_ raw: String) -> String {
        tones.contains(raw) ? raw : defaultTone
    }

    public static func voice(_ raw: String) -> String {
        voices.contains { $0.id == raw } ? raw : defaultVoice
    }

    /// The shell script that sets it up in `folder`. Each step prints a `STEP` line the installer shows. Run with
    /// Homebrew's folders on PATH; it needs git and uv.
    public static func installScript(folder: URL) -> String {
        let dir = shellQuoted(folder.path)
        let files = weightFiles.joined(separator: " ")
        return """
        set -euo pipefail
        # Each step runs in the background and is waited for, so a cancel (SIGTERM) ends it rather than waiting.
        trap 'pkill -TERM -P $$ 2>/dev/null; exit 143' TERM INT
        run() { "$@" & wait $! }
        for tool in git uv; do
          command -v "$tool" >/dev/null || { echo "MISSING $tool"; exit 3; }
        done
        DIR=\(dir)
        if [ ! -d "$DIR/.git" ]; then
          echo "STEP Getting Caramel-2"
          run git clone --quiet \(repository) "$DIR"
        fi
        cd "$DIR"
        run git fetch --quiet origin \(commit) 2>/dev/null || true
        run git checkout --quiet --force \(commit)
        echo "STEP Setting up Python"
        run uv venv --quiet --allow-existing --python 3.12 .venv
        run uv pip install --quiet --python .venv/bin/python -r requirements.txt
        # caramel-2 pins scipy 1.15.3, whose wheel macOS 27's loader refuses (__thread_bss); 1.18.1 loads and works.
        run uv pip install --quiet --python .venv/bin/python scipy==\(scipyVersion)
        echo "STEP Downloading the model (about 2.4 GB)"
        run .venv/bin/hf download \(weightsRepository) \(files) --revision \(weightsRevision) --local-dir weights
        echo "STEP Done"
        """
    }

    static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The helper, run as `.venv/bin/python -I caramel-ambient.py <folder>`. It speaks `VoiceWire`: a JSON request a
    /// line on stdin; a header, float32 frames and an empty frame on stdout. It loads the model once, then makes each
    /// line with `CaramelEngine.generate`, so it only uses caramel.py's public API.
    public static let helperScript = #"""
    import json, os, struct, sys, tempfile
    from pathlib import Path

    root = sys.argv[1]
    sys.path.insert(0, root)
    out = sys.stdout.buffer
    sys.stdout = sys.stderr  # anything the model prints goes to the log, never into the audio

    def send_header(id, rate=None, error=None):
        header = {"id": id}
        if rate is not None:
            header["sampleRate"] = rate
        if error is not None:
            header["error"] = error
        out.write((json.dumps(header, sort_keys=True) + "\n").encode())
        out.flush()

    def send_samples(samples):
        data = samples.astype("<f4").tobytes()
        for start in range(0, len(data), 1 << 20):
            chunk = data[start:start + (1 << 20)]
            out.write(struct.pack("<I", len(chunk)))
            out.write(chunk)
        out.write(struct.pack("<I", 0))
        out.flush()

    os.chdir(root)
    import numpy as np
    import soundfile as sf
    import caramel

    engine = caramel.CaramelEngine()
    scratch = tempfile.mkdtemp(prefix="ambient-caramel-")
    print("caramel-ambient: ready", file=sys.stderr, flush=True)

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except ValueError:
            continue
        id = str(request.get("id", ""))
        try:
            voice = request.get("voice") or caramel.VOICES[0]
            tone = request.get("tone") or "normal"
            best_of = max(1, min(4, int(request.get("bestOf") or 1)))
            text = request.get("text", "").strip()
            if not text:
                raise ValueError("there is no text")
            path = os.path.join(scratch, id + ".wav")
            engine.generate(text, voice=voice, style=tone, best_of=best_of, output=Path(path))
            samples, rate = sf.read(path, dtype="float32", always_2d=False)
            os.remove(path)
            if samples.ndim > 1:
                samples = samples.mean(axis=1)
            send_header(id, rate=int(rate))
            send_samples(np.ascontiguousarray(samples, dtype=np.float32))
        except Exception as error:
            print(f"caramel-ambient: {error!r}", file=sys.stderr, flush=True)
            send_header(id, error=str(error)[:200] or type(error).__name__)
    """#
}
