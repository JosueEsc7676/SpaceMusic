import Foundation
import SQLite3

/// Base SQLite del iPhone (spacemusic.db en Application Support), la misma idea que en Android (Base.java):
/// las copias de cada pantalla y lo guardado por la app viven en una sola base, con su fecha, en vez de cientos
/// de archivos sueltos. Leer y escribir es más rápido, se sabe qué tan reciente es cada copia y se limpia sola
/// (máximo ~60 MB; se borran primero las más viejas).
final class BaseLocal: @unchecked Sendable {
    static let compartida = BaseLocal()
    private var db: OpaquePointer?
    private let cola = DispatchQueue(label: "SpaceMusic.base")
    private static let limite = 60 * 1024 * 1024
    private var escriturasDesdeLimpieza = 0
    private static let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var url = base.appendingPathComponent("spacemusic.db")
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { db = nil; return }
        var valores = URLResourceValues(); valores.isExcludedFromBackup = true
        try? url.setResourceValues(valores)
        ejecutar("PRAGMA journal_mode=WAL")
        ejecutar("PRAGMA synchronous=NORMAL")
        ejecutar("CREATE TABLE IF NOT EXISTS copias (clave TEXT PRIMARY KEY, datos BLOB NOT NULL, fecha REAL NOT NULL, tam INTEGER NOT NULL)")
        ejecutar("CREATE INDEX IF NOT EXISTS copias_fecha ON copias(fecha)")
    }

    private func ejecutar(_ sql: String) { if let db { sqlite3_exec(db, sql, nil, nil, nil) } }

    func guardar(_ datos: Data, clave: String) {
        cola.async { [self] in
            guard let db else { return }
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO copias (clave, datos, fecha, tam) VALUES (?, ?, ?, ?)", -1, &st, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, clave, -1, Self.SQLITE_TRANSIENT)
            _ = datos.withUnsafeBytes { sqlite3_bind_blob(st, 2, $0.baseAddress, Int32($0.count), Self.SQLITE_TRANSIENT) }
            sqlite3_bind_double(st, 3, Date().timeIntervalSince1970)
            sqlite3_bind_int64(st, 4, Int64(datos.count))
            sqlite3_step(st)
            escriturasDesdeLimpieza += 1
            if escriturasDesdeLimpieza >= 50 { escriturasDesdeLimpieza = 0; limpiar() }
        }
    }

    /// La copia y cuándo se guardó (nil si no hay).
    func leer(_ clave: String) -> (datos: Data, fecha: Date)? {
        cola.sync { () -> (datos: Data, fecha: Date)? in
            guard let db else { return nil }
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT datos, fecha FROM copias WHERE clave = ?", -1, &st, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, clave, -1, Self.SQLITE_TRANSIENT)
            guard sqlite3_step(st) == SQLITE_ROW else { return nil }
            let n = Int(sqlite3_column_bytes(st, 0))
            var datos = Data()
            if n > 0, let p = sqlite3_column_blob(st, 0) { datos = Data(bytes: p, count: n) }
            return (datos, Date(timeIntervalSince1970: sqlite3_column_double(st, 1)))
        }
    }

    func quitar(_ clave: String) {
        cola.async { [self] in
            guard let db else { return }
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM copias WHERE clave = ?", -1, &st, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_text(st, 1, clave, -1, Self.SQLITE_TRANSIENT)
            sqlite3_step(st)
        }
    }

    /// Borra todo lo de una cuenta (al cerrar sesión): las claves empiezan con su carpeta.
    func quitarPrefijo(_ prefijo: String) {
        cola.async { [self] in
            guard let db else { return }
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM copias WHERE substr(clave, 1, ?) = ?", -1, &st, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(st) }
            sqlite3_bind_int(st, 1, Int32(prefijo.utf8.count))
            sqlite3_bind_text(st, 2, prefijo, -1, Self.SQLITE_TRANSIENT)
            sqlite3_step(st)
        }
    }

    /// Pasado el límite se borran las copias más viejas (dentro de la cola).
    private func limpiar() {
        guard let db else { return }
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(SUM(tam), 0) FROM copias", -1, &st, nil) == SQLITE_OK else { return }
        var total: Int64 = 0
        if sqlite3_step(st) == SQLITE_ROW { total = sqlite3_column_int64(st, 0) }
        sqlite3_finalize(st)
        guard total > Int64(Self.limite) else { return }
        var sobra = total - Int64(Self.limite) * 8 / 10
        var claves: [String] = []
        guard sqlite3_prepare_v2(db, "SELECT clave, tam FROM copias ORDER BY fecha", -1, &st, nil) == SQLITE_OK else { return }
        while sobra > 0, sqlite3_step(st) == SQLITE_ROW {
            if let c = sqlite3_column_text(st, 0) { claves.append(String(cString: c)) }
            sobra -= sqlite3_column_int64(st, 1)
        }
        sqlite3_finalize(st)
        ejecutar("BEGIN")
        for c in claves {
            var b: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM copias WHERE clave = ?", -1, &b, nil) == SQLITE_OK {
                sqlite3_bind_text(b, 1, c, -1, Self.SQLITE_TRANSIENT)
                sqlite3_step(b)
            }
            sqlite3_finalize(b)
        }
        ejecutar("COMMIT")
    }
}
