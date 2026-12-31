@async @database @conn @members_only_spots
Feature: Attendance when a huddl becomes members only
  Scenario: A member on the waitlist gets the seat released by a drop-in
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
    When I visit the edit page for huddl "Game Night"
    And I check "Members only"
    And I click the "Save changes" button
    Then I should see "Huddl updated successfully"
    And "next@example.com" is confirmed for "Game Night"
    And "next@example.com" has one notification about getting a spot at "Game Night"
    And "guest@example.com" is no longer attending "Game Night"
    And "queue@example.com" is no longer attending "Game Night"
    And "guest@example.com" is told their spot at "Game Night" was released
    And "queue@example.com" is told their spot at "Game Night" was released

  Scenario Outline: A members-only series keeps its dates and releases drop-in spots
    Given a group has a weekly series that people are going to
    When the owner makes the whole series members only through "<api>"
    Then the original dates are members only and the drop-in has no spots on them
    And the drop-in is told once that their spots were released

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
