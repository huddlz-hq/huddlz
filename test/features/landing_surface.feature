@async @database @conn @landing_surface
Feature: Landing surface
  As a first-time visitor
  I want to say what I'm into and see what's on straight away
  So that I can find a huddl worth showing up to before I sign up

  Background:
    Given the following users exist:
      | email                               | role     | display_name |
      | regular+landing-surface@example.com | verified | Regular User |

  Scenario: A visitor is asked what they are into
    When I visit "/"
    Then I should see "What are you into?" as the page heading
    And I should see "Sign in"
    And I should see "Join huddlz"

  Scenario: Visitor searches for huddlz from the landing page
    Given there are upcoming huddlz in the system
    When I visit "/"
    And I search the landing page for "Elixir"
    Then I should see huddlz matching "Elixir"

  Scenario: The page answers while the visitor is typing
    Given a group based in New York is hosting these huddlz:
      | title        | type      | place    | starts in days |
      | Harbor Chess | in person | New York | 1              |
      | Newark Chess | in person | Newark   | 2              |
      | Harbor Walk  | in person | New York | 3              |
    When I visit "/"
    And I say I'm into "chess"
    Then I should see "2 huddlz for “chess”" as the page heading
    When I click the "Show 2 huddlz" button
    Then I should see "Results for “chess”" as the page heading
    And I should see "Harbor Chess"
    And I should see "Newark Chess"
    And I should not see "Harbor Walk"

  Scenario: Taking the words back asks the question again
    Given there are upcoming huddlz in the system
    When I visit "/"
    And I say I'm into "Elixir"
    And I say I'm into ""
    Then I should see "What are you into?" as the page heading

  Scenario: Asking for anything means every huddl
    Given a group based in New York is hosting these huddlz:
      | title        | type      | place    | starts in days |
      | Harbor Chess | in person | New York | 1              |
      | Harbor Walk  | in person | New York | 3              |
    When I visit "/"
    And I say I'm into "anything"
    Then I should see "2 huddlz" as the page heading
    When I click the "Show 2 huddlz" button
    Then I should see "Harbor Chess"
    And I should see "Harbor Walk"

  Scenario: The answer is about the place the visitor picked
    Given a group based in New York is hosting these huddlz:
      | title        | type      | place    | starts in days |
      | Austin Chess | in person | Austin   | 1              |
      | Harbor Chess | in person | New York | 2              |
      | Chess Call   | virtual   |          | 3              |
    When I visit "/"
    And I pick Austin as my place
    And I say I'm into "chess"
    Then I should see "1 huddl for “chess” near Austin, plus 1 online" as the page heading
    When I click the "Show 2 huddlz" button
    Then I should see "Austin Chess"
    And I should see "Chess Call"
    And I should not see "Harbor Chess"

  Scenario: Picking a place changes the answer to what is already typed
    Given a group based in New York is hosting these huddlz:
      | title        | type      | place    | starts in days |
      | Austin Chess | in person | Austin   | 1              |
      | Harbor Chess | in person | New York | 2              |
    When I visit "/"
    And I say I'm into "chess"
    Then I should see "2 huddlz for “chess”" as the page heading
    When I pick Austin as my place
    Then I should see "1 huddl for “chess” near Austin" as the page heading

  Scenario: Only online huddlz match near the place
    Given a group based in New York is hosting these huddlz:
      | title      | type    | place | starts in days |
      | Chess Call | virtual |       | 1              |
    When I visit "/"
    And I pick Austin as my place
    And I say I'm into "chess"
    Then I should see "Nothing for “chess” near Austin yet, but 1 online" as the page heading

  Scenario: Everything that matches is farther away
    Given a group based in New York is hosting these huddlz:
      | title        | type      | place    | starts in days |
      | Harbor Chess | in person | New York | 1              |
    When I visit "/"
    And I pick Austin as my place
    And I say I'm into "chess"
    Then I should see "Nothing for “chess” near Austin yet" as the page heading
    When I click the "Show 1 farther away" button
    Then I should see "Nothing near Austin yet, so these are farther away."
    And I should see "Harbor Chess"

  Scenario: Nobody has started what the visitor is into
    When I visit "/"
    And I say I'm into "falconry"
    Then I should see "Nobody’s started “falconry” yet." as the page heading
    When I click link "Start the first one"
    Then I should see "Create your account" as the page heading

  Scenario: Visitor browses everything near their place
    Given a group based in New York is hosting these huddlz:
      | title        | type      | place    | starts in days |
      | Austin Chess | in person | Austin   | 1              |
      | Harbor Chess | in person | New York | 2              |
    When I visit "/"
    And I pick Austin as my place
    And I click link "Browse everything nearby"
    Then I should see "Austin Chess"
    And I should not see "Harbor Chess"

  Scenario: Visitor narrows the landing search to a place
    When I visit "/"
    And I type "aus" in the location field
    And I select "Austin" from the location suggestions
    And I click the "Find huddlz" button
    Then the location filter should be active with "Austin, TX, USA"

  Scenario: Pressing Enter on a place offers places and keeps the search
    When I visit "/"
    And I say I'm into "falconry"
    And I press Enter after typing "aus" in the location field
    Then I should see location suggestions
    And I should see "Nobody’s started “falconry” yet." as the page heading

  Scenario: A landing search waits for the picked place before opening Discover
    When I visit "/"
    And I type "aus" in the location field
    And I pick "Austin" from the location suggestions while its details are still loading
    And I click the "Find huddlz" button
    Then the search waits for the place
    When the place details arrive
    Then Discover opens searching near "Austin, TX, USA"

  Scenario: A failed place lookup leaves Near empty
    When I visit "/"
    And I type "aus" in the location field
    And I pick "Austin" from the location suggestions while its details are still loading
    And the place lookup fails
    Then the location filter should not be active
    And I should see "Location search is currently unavailable"
    When I click the "Find huddlz" button
    Then Discover searches without a place

  Scenario: Clearing Near while the place is loading keeps it out of the search
    When I visit "/"
    And I type "aus" in the location field
    And I pick "Austin" from the location suggestions while its details are still loading
    And I clear the selected location
    And the cleared place's lookup finishes
    And I click the "Find huddlz" button
    Then Discover searches without a place

  Scenario: Editing Near while the place is loading keeps it out of the search
    When I visit "/"
    And I type "aus" in the location field
    And I pick "Austin" from the location suggestions while its details are still loading
    And I reopen Near and erase the place
    And I click the "Find huddlz" button
    Then Discover searches without a place

  Scenario: Erasing a picked place keeps it out of the search
    When I visit "/"
    And I type "aus" in the location field
    And I select "Austin" from the location suggestions
    And I reopen Near and erase the place
    And I click the "Find huddlz" button
    Then Discover searches without a place

  Scenario: Authenticated user is redirected from / to /agenda
    Given I am signed in as "regular+landing-surface@example.com"
    When I visit "/"
    Then I should see "Agenda"
    And I should see "What's next"
