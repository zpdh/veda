Feature: Leaderboards API
  As a Veda client
  I want leaderboard data from the Monumenta API and Veda's weight leaderboard
  So that users can browse rankings and the Global board

  Background:
    Given the Veda API is running with base path "/api/v1"

  Scenario: List all objectives
    When I request "GET /api/v1/leaderboards"
    Then the response is 200
    And the body contains "objectives" with fields "objective", "displayName", "category", "weighted"
    And objectives come from the cached Monumenta "/leaderboards" response

  Scenario: Get a page of an objective leaderboard
    When I request "GET /api/v1/leaderboards/Zenith?page=2&limit=50"
    Then the response is 200
    And the body mirrors the Monumenta shape with "objective", "displayName", "category", "page", "limit", "total", "scores"
    And each score has "rank", "name", "score"
    And repeated requests within the cache TTL are served from cache

  Scenario: Unknown objective
    When I request "GET /api/v1/leaderboards/DoesNotExist"
    Then the response is 404 with errorCode "ERR_NOT_FOUND"

  Scenario: Upstream is unavailable
    Given the Monumenta API fails or times out
    And no stale cache entry exists
    When I request "GET /api/v1/leaderboards/Zenith"
    Then the response is 502 "ERR_UPSTREAM_UNAVAILABLE" or 504 "ERR_UPSTREAM_TIMEOUT"

  Scenario: Weight leaderboard is served from the snapshot
    Given a snapshot with weighted entries has been loaded
    When I request "GET /api/v1/leaderboards/weight"
    Then the response is 200
    And entries are ordered by weight descending with rank starting at 1
    And each entry has "rank", "player", "weight" rounded to 2 decimals
    And "generatedAt" is the snapshot generation time

  Scenario: Weight leaderboard without a snapshot
    Given no snapshot has been loaded
    When I request "GET /api/v1/leaderboards/weight"
    Then the response is 503 with errorCode "ERR_SNAPSHOT_UNAVAILABLE"

  Scenario: Meta endpoint reports snapshot state
    When I request "GET /api/v1/meta"
    Then the response is 200
    And "snapshot" is null when none is loaded, otherwise contains "generatedAt", "objectives", "players"
