Feature: Players UI
  As a visitor
  I want to search players and view a profile with rankings and achievement progress
  So that I can see how a player performs

  Scenario: Player search
    When I type in the player search box
    Then suggestions come from "GET /api/v1/players?q=" debounced
    And the combobox is keyboard accessible with ARIA attributes
    And submitting navigates to "/players/:playerName" URL-encoded

  Scenario: Player profile
    When I open "/players/wucatgoty"
    Then the profile loads from "GET /api/v1/players/wucatgoty" and "GET /api/v1/players/wucatgoty/achievements"
    And I see weight, weight rank, total entries, top-10 board badges and achievement progress
    And rankings are sorted by rank ascending with links to each objective
    And no playtime fields are shown

  Scenario: Unknown player
    Given the player does not exist
    Then a not-found state is shown with the search box still available

  Scenario: Loading and errors
    While requests are pending skeletons are shown
    And failures show an error state with retry
