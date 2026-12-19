Feature: Players API
  As a Veda client
  I want player search, profiles and advancement progress
  So that users can inspect a player's rankings and achievements

  Scenario: Prefix search for players
    Given a snapshot with player index loaded
    When I request "GET /api/v1/players?q=wuc&limit=10"
    Then the response is 200
    And "players" contains at most 10 names starting with "wuc" case-insensitively

  Scenario: Player profile from snapshot
    Given a snapshot where player "wucatgoty" appears on objectives
    When I request "GET /api/v1/players/wucatgoty"
    Then the response is 200
    And the body has "player", "weight", "weightRank", "totalEntries", "entries"
    And entries are sorted by rank ascending
    And each entry has "objective", "displayName", "category", "score", "rank", "total", "weighted"
    And lookup is case-insensitive

  Scenario: Unknown player
    When I request "GET /api/v1/players/NoSuchPlayer"
    Then the response is 404 with errorCode "ERR_PLAYER_NOT_FOUND"

  Scenario: Achievement progress excludes limited-edition advancements
    Given advancement definitions contain normal and limited-edition advancements
    And player data has done=true for some of each plus an unknown advancement id and "DataVersion"
    When I request "GET /api/v1/players/wucatgoty/achievements"
    Then "completed" counts only done non-limited-edition ids present in definitions
    And "total" equals the number of non-limited-edition definitions
    And "DataVersion" and unknown ids are ignored

  Scenario: Achievement progress matches the official leaderboard
    Given live data for "wucatgoty"
    When I request "GET /api/v1/players/wucatgoty/achievements"
    Then "completed" equals the count on "/advleaderboard?search=wucatgoty"
    And "total" equals 1378 for the 2026-12-18 definitions snapshot

  Scenario: Player data missing upstream
    Given the Monumenta API returns 404 for the player's advancement data
    When I request "GET /api/v1/players/Ghost/achievements"
    Then the response is 404 with errorCode "ERR_PLAYER_NOT_FOUND"
