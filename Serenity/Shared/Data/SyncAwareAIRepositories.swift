import Foundation
import GRDB

final class SyncAwareStandupRepository: StandupRepository {
  private let underlying: GRDBStandupRepository
  private let pendingStore: PendingSyncChangeStore

  init(underlying: GRDBStandupRepository, pendingStore: PendingSyncChangeStore) {
    self.underlying = underlying
    self.pendingStore = pendingStore
  }

  func fetchAll(limit: Int) throws -> [StandupEntity] {
    try underlying.fetchAll(limit: limit)
  }

  func fetchLatest() throws -> StandupEntity? {
    try underlying.fetchLatest()
  }

  func fetchByID(_ id: String) throws -> StandupEntity? {
    try underlying.fetchByID(id)
  }

  func save(_ standup: StandupEntity) throws {
    try underlying.dbQueue.write { db in
      try underlying.save(standup, in: db)
      try pendingStore.enqueue(entityType: SyncEntityType.standup, entityId: standup.id, operation: .upsert, in: db)
    }
  }

  func delete(id: String) throws {
    try underlying.dbQueue.write { db in
      try underlying.delete(id: id, in: db)
      try pendingStore.enqueue(entityType: SyncEntityType.standup, entityId: id, operation: .delete, in: db)
    }
  }

  func applyRemoteUpsert(_ standup: StandupEntity) throws {
    try underlying.save(standup)
  }

  func applyRemoteDelete(id: String) throws {
    try underlying.delete(id: id)
  }

  func applyRemoteUpsert(_ standup: StandupEntity, in db: Database) throws {
    try underlying.save(standup, in: db)
  }

  func applyRemoteDelete(id: String, in db: Database) throws {
    try underlying.delete(id: id, in: db)
  }
}
