@async @database @conn @api_turnout_ordering
Feature: Turnout stays out of API listings
  As an organizer
  I want the turnout I record to stay with my group's organizers
  So that nobody else can work out how many people came from how the API lists huddlz

  Background:
    Given the following users exist:
      | email                       | display_name | role    |
      | host+ordering@example.com   | Host User    | regular |
      | member+ordering@example.com | Member User  | regular |
    And a public group "Ordering Portland Elixir" exists with owner "host+ordering@example.com"
    And "member+ordering@example.com" is a member of "Ordering Portland Elixir"
    And these huddlz in "Ordering Portland Elixir" have ended with recorded turnout:
      | title           | ended days ago | in the room |
      | Hack night      | 4              | 40          |
      | Lightning talks | 3              | 5           |
      | Book club       | 2              | 12          |

  Scenario Outline: A visitor cannot order past huddlz by turnout
    When a visitor lists past huddlz on "<api>" ordered by turnout
    Then the API refuses the ordering

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: Nobody signed in can order past huddlz by turnout
    When "<viewer>" lists past huddlz on "<api>" ordered by turnout
    Then the API refuses the ordering

    Examples:
      | viewer                      | api      |
      | member+ordering@example.com | JSON:API |
      | member+ordering@example.com | GraphQL  |
      | host+ordering@example.com   | JSON:API |
      | host+ordering@example.com   | GraphQL  |

  Scenario: Visitors can choose public details when filtering huddlz
    When a visitor looks up the available GraphQL filters for huddlz
    Then they can filter by title
    And recorded turnout is absent from the available filters

  Scenario Outline: Paging through past huddlz never carries a turnout
    When a visitor pages through past huddlz on "<api>"
    Then the huddlz are listed in this order:
      | title           |
      | Hack night      |
      | Lightning talks |
      | Book club       |
    And no page of the listing carries a turnout

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
