import Foundation
import GeoTagCore

let a = Array(CommandLine.arguments.dropFirst())
guard a.count == 2 || a.count == 4 && a[2] == "--csv", a[0] == "scan" else { print("usage: geotag scan FOLDER [--csv NEW_FILE]\nReads GPS from photos and their .xmp sidecars. Writes nothing in the folder."); exit(2) }
do { let s = try Scanner.run(a[1]); print(s.summary); if a.count == 4 { try s.export(to: a[3]); print("Saved \(a[3])") }; exit(s.complete ? 0 : 1) } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
