@async @database @conn @huddlz_near_a_place
Feature: Finding huddlz near a place
  As someone looking for something to do
  I want a search near a place to show what I can actually get to
  So that I find my next huddl

  Background:
    Given a group based in New York is hosting these huddlz:
      | title         | type      | place    | starts in days |
      | Poetry Call   | virtual   |          | 1              |
      | Hybrid Meetup | hybrid    | Yonkers  | 2              |
      | Newark Chess  | in person | Newark   | 3              |
      | Harbor Walk   | in person | New York | 4              |
      | Austin Picnic | in person | Austin   | 5              |

  Scenario: Virtual huddlz are listed wherever someone searches
    When I look for huddlz near Austin
    Then I should see "Poetry Call"
    And I should not see "Harbor Walk"
    And I should not see "Hybrid Meetup"

  Scenario: A virtual huddl has no distance
    When I look for huddlz near New York
    Then "Harbor Walk" is listed with its distance
    And "Poetry Call" is listed without a distance

  Scenario: The nearest huddlz come first
    When I look for huddlz near New York
    And I sort huddlz by "Nearest"
    Then huddlz are listed in this order:
      | title         |
      | Harbor Walk   |
      | Newark Chess  |
      | Hybrid Meetup |
      | Poetry Call   |

  Scenario: Nearest needs somewhere to measure from
    When I look for huddlz anywhere
    Then I cannot sort huddlz by "Nearest"

  Scenario: Huddlz farther away are one step from the end of the list
    When I look for huddlz near New York
    Then I should see "1 more is farther than 25 miles from New York."
    And I should not see "Austin Picnic"
    When I click link "Show those"
    Then huddlz are listed in this order:
      | title         |
      | Harbor Walk   |
      | Newark Chess  |
      | Hybrid Meetup |
      | Austin Picnic |
      | Poetry Call   |

  Scenario: Choosing a distance again leaves out what is farther
    When I look for huddlz near New York
    And I click link "Show those"
    Then I should see "Any distance"
    When I expand the discover distance to 100 miles
    Then I should not see "Austin Picnic"
    And I should see "1 more is farther than 100 miles from New York."

  Scenario: Any distance is one step past the longest one
    When I look for huddlz near New York
    And I expand the discover distance to 100 miles
    Then I should not see "Austin Picnic"
    When I expand the discover distance as far as it goes
    Then I should see "Any distance"
    And I should see "Austin Picnic"

  Scenario: Searching again stays near the same place
    When I look for huddlz near New York
    And I search from the top of the page for "chess"
    Then I should see "Newark Chess"
    When I search from the top of the page for "picnic"
    Then I should see "Nothing near New York yet"
    And I should see "1 huddl for “picnic” is farther away."

  Scenario: Searching again stays at any distance
    When I look for huddlz near New York
    And I click link "Show those"
    And I search from the top of the page for "picnic"
    Then I should see "Nothing near New York yet, so these are farther away."
    And I should see "Austin Picnic"

  Scenario: Nothing is near the place searched
    When I look for "in person" huddlz near Marfa
    Then I should see "Nothing near Marfa yet"
    And I should see "3 huddlz are farther away."
    When I click link "Show 3 farther away"
    Then I should see "Nothing near Marfa yet, so these are farther away."
    And huddlz are listed in this order:
      | title         |
      | Austin Picnic |
      | Newark Chess  |
      | Harbor Walk   |

  Scenario: Nothing matches at any distance
    When I look for "in person" huddlz about "falconry" near Marfa
    Then I should see "Nothing matches those filters"
    And I should not see "farther away"

  Scenario: An organizer can start the first huddl near a place
    Given I organize one group
    When I look for "in person" huddlz near Marfa
    And I click link "Start the first one"
    Then I should see "Schedule a huddl" as the page heading

  Scenario: Someone without a group starts with the group
    Given I do not organize any groups
    When I look for "in person" huddlz near Marfa
    And I click link "Start the first one"
    Then I should see "Create a group" as the page heading

  Scenario Outline: API clients can ask for the nearest huddlz first
    When a client asks "<api>" for huddlz near New York, nearest first
    Then the API lists huddlz with these distances:
      | title         | miles |
      | Harbor Walk   | 0     |
      | Newark Chess  | 9     |
      | Hybrid Meetup | 16    |
      | Poetry Call   |       |

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: API clients can look at any distance from a place
    When a client asks "<api>" for huddlz at any distance from Marfa, nearest first
    Then the first huddl the API lists is "Austin Picnic"

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
