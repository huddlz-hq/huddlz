@async @database @conn @private_group_spots
Feature: Attendance when a group becomes private
  Scenario: A member gets the seat when their group becomes private
    Given the following users exist:
      | email             | display_name | role |
      | host@example.com  | Host         | user |
      | guest@example.com | Guest        | user |
      | queue@example.com | Queued Guest | user |
      | next@example.com  | Next Member  | user |
    And a public group "Board Games" exists with owner "host@example.com"
    And "next@example.com" is a member of "Board Games"
    And the following capped huddl exists in "Board Games":
      | title      | description | event_type | starts_at    | virtual_link        | max_attendees |
      | Game Night | Board games | virtual    | tomorrow 2pm | https://example.com | 2             |
    And "guest@example.com" has RSVPed to "Game Night"
    And "queue@example.com" is on the waitlist for "Game Night"
    And "next@example.com" is on the waitlist for "Game Night"
    And I am signed in as "host@example.com"
    When I visit the edit page for "Board Games"
    And I uncheck "Public group"
    And I click "Save changes"
    Then I should see "Visibility is now private"
    And "next@example.com" is confirmed for "Game Night"
    And the agent for "next@example.com" shows a confirmed spot for "Game Night"
    And "next@example.com" has one notification about getting a spot at "Game Night"
    And "guest@example.com" is no longer attending "Game Night"
    And "queue@example.com" is no longer attending "Game Night"
    And "guest@example.com" is told their spot at "Game Night" was released
    And "queue@example.com" is told their spot at "Game Night" was released

  Scenario Outline: A drop-in's RSVPs across a series are released together
    Given a group has a weekly series that people are going to
    When the owner makes the series' group private through "<api>"
    Then the drop-in has no spots on any of the original dates
    And the drop-in is told once that their spots were released

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
