Feature: Snapshot ingest and weight
  As the Veda operator
  I want a scheduled job to ingest Monumenta leaderboards and compute weight
  So that weight and player endpoints are fast and do not hammer the upstream API

  Scenario: Build a snapshot
    Given the Monumenta API lists objectives
    When the ingest job runs
    Then it fetches every objective's pages with limit=100 and bounded concurrency
    And it writes a gzipped snapshot atomically and updates the "latest" pointer
    And the snapshot contains generatedAt, objective metadata and entries, computed weights, and a lowercase player index
    And the API process hot-reloads the new snapshot without restart

  Scenario: Weight computation
    Given a player's entries on configured objectives
    Then weight uses the existing formula: effective playtime curve, leaderboard weight 15*sqrt(groupSize/4), rank boosts 1/2/3 = 6/4/2%, and HHI diversification penalty up to 30%
    And objectives missing from config/leaderboards.json are excluded from weight but still listed and ranked
    And results match golden values from the existing weight tests

  Scenario: Legacy leaderboard config
    Given config/leaderboards.json maps the 11 legacy objectives
    Then each entry has estimatedTimePerCompletionMinutes and groupSize matching the legacy seed
    And "weighted" is true for those objectives and false for the rest

  Scenario: Snapshot file corruption or missing
    Given the latest pointer is missing or unreadable
    When the API starts
    Then proxy endpoints still work
    And snapshot endpoints return 503 ERR_SNAPSHOT_UNAVAILABLE
