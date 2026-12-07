import SQLiteData

extension DatabaseMigrator {
    mutating func registerHealthMetricsMigration() {
        registerMigration("createHealthMetrics") { db in
            try db.execute(sql: """
                CREATE TABLE "bodyMeasurements" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "timestamp" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "kindValue" TEXT NOT NULL DEFAULT 'weight',
                    "value" REAL NOT NULL DEFAULT 0,
                    "sourceValue" TEXT NOT NULL DEFAULT 'manual',
                    "hkUUID" TEXT
                ) STRICT;
                CREATE INDEX "bodyMeasurements_timestamp" ON "bodyMeasurements" ("timestamp");
                CREATE INDEX "bodyMeasurements_hkUUID" ON "bodyMeasurements" ("hkUUID");

                CREATE TABLE "movements" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "timestamp" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "kindValue" TEXT NOT NULL DEFAULT 'workout',
                    "activity" TEXT NOT NULL DEFAULT '',
                    "durationSeconds" REAL,
                    "distanceMeters" REAL,
                    "steps" INTEGER,
                    "note" TEXT,
                    "sourceValue" TEXT NOT NULL DEFAULT 'manual',
                    "hkUUID" TEXT
                ) STRICT;
                CREATE INDEX "movements_timestamp" ON "movements" ("timestamp");
                CREATE INDEX "movements_hkUUID" ON "movements" ("hkUUID");

                CREATE TABLE "metricSettings" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "heightCm" REAL,
                    "unitValue" TEXT NOT NULL DEFAULT 'metric',
                    "dailyStepTarget" INTEGER NOT NULL DEFAULT 8000,
                    "weeklyWorkoutTarget" INTEGER NOT NULL DEFAULT 3
                ) STRICT;
                """)
        }
    }
}
