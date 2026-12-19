Feature: Leaderboards UI
  As a visitor
  I want to browse objectives, filter by category, paginate scores and view the Global board
  So that I can explore Monumenta rankings

  Scenario: Browse leaderboards
    When I open "/leaderboards"
    Then objectives load from "GET /api/v1/leaderboards"
    And I can filter objectives by category and search by name
    And selecting an objective updates the URL query parameters

  Scenario: Paginated scores
    Given an objective is selected
    When the scores load
    Then I see rank, player and score with top-3 medal styling
    And pagination controls reflect page, limit and total
    And changing page updates the URL and preserves previous rows while loading

  Scenario: Global weight board
    When I select the Global board
    Then I see entries from "GET /api/v1/leaderboards/weight" with rank, player and weight

  Scenario: Error and empty states
    Given the API returns an error or the snapshot is unavailable
    Then an error state with a retry action is shown instead of a bare loading message

  Scenario: Deep link
    When I open "/leaderboards?objective=Zenith&page=2"
    Then the objective and page are preselected and the scores are requested
