@async @database @conn
Feature: Watching a group before joining it
  As someone who isn't ready to join a group
  I want to see what it has coming up
  So that I can tell whether I'd want to be part of it

  Background:
    Given the following users exist:
      | email                 | display_name |
      | owner.w@example.com   | Owner Olive  |
      | wren.w@example.com    | Wren Moss    |
    And a public group "Watched Tuesday Runners" exists with owner "owner.w@example.com"
    And I am signed in as "wren.w@example.com"

  Scenario: A watched group shows what it has coming up, then how it has been doing
    Given "Watched Tuesday Runners" has held a huddl with 2 RSVPs in each of the last 5 weeks
    And an upcoming huddl "Long Run" exists in "Watched Tuesday Runners"
    And 3 more people have RSVPd to "Long Run"
    When I visit the group page for "Watched Tuesday Runners"
    And I click the "Watch" button
    And I click "Watch" in the sidebar
    Then I should see "Neighborhood watch" as the page heading
    And the sidebar marks "Watch" as the current page
    And my neighborhood says "Next up: Long Run"
    And my watch on "Watched Tuesday Runners" says it meets for "Long Run" with 4 going
    And my watch on "Watched Tuesday Runners" says "Steady. 5 huddlz in the last 12 weeks, with about 2 RSVPs each."

  Scenario: A group that stopped meeting has gone quiet
    Given "Watched Tuesday Runners" started a year ago
    And "Watched Tuesday Runners" last held a huddl 8 weeks ago
    And I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    Then my neighborhood says "It's quiet right now."
    And my watch on "Watched Tuesday Runners" says "Nothing public planned right now"
    And my watch on "Watched Tuesday Runners" says "Gone quiet"

  Scenario: Finding groups nearby on a first visit
    Given an upcoming huddl "Long Run" exists in "Watched Tuesday Runners"
    When I visit "/watch"
    Then my neighborhood says "Where's your neighborhood?"
    When I type "saint" in the location field
    And I select "Saint Augustine" from the location suggestions
    Then I should see "Saint Augustine is saved to your profile. Discover starts there too."
    And my neighborhood says "These groups are near Saint Augustine."
    And my neighborhood says "Long Run"
    When I watch "Watched Tuesday Runners" from my neighborhood
    Then my neighborhood says "Watched Tuesday Runners moved in."
    And my watch on "Watched Tuesday Runners" says "Long Run"
    When I visit "/discover"
    Then the location filter should be active with "Saint Augustine, FL, USA"

  Scenario: A city already on my profile is not asked for again
    Given my home location is "Austin, TX, USA"
    When I visit "/watch"
    Then my neighborhood says "Nobody near Austin yet."
    When I click the "Change city" button
    And I click the "Cancel" button
    Then my neighborhood says "Nobody near Austin yet."
    When I click the "Change city" button
    And I type "saint" in the location field
    And I select "Saint Augustine" from the location suggestions
    Then my neighborhood says "These groups are near Saint Augustine."
    And my neighborhood says "Watched Tuesday Runners"

  Scenario: Coming back to choose more groups
    Given a public group "Watched Book Club" exists with owner "owner.w@example.com"
    And my home location is near "Watched Book Club"
    When I visit "/watch"
    And I watch "Watched Tuesday Runners" from my neighborhood
    And I visit "/watch"
    Then the first house in my neighborhood is "Watched Tuesday Runners"
    When I click the "Stop watching" button
    And I watch "Watched Tuesday Runners" from my neighborhood
    Then the first house in my neighborhood is "Watched Book Club"
    When I watch "Watched Book Club" from my neighborhood
    Then my neighborhood says "Watched Book Club moved in."

  Scenario: Seeing who meets on a day
    Given a public group "Watched Book Club" exists with owner "owner.w@example.com"
    And "Watched Tuesday Runners" has "Long Run" planned 3 days from now
    And "Watched Book Club" has "First Chapter" planned 5 days from now
    And I am watching "Watched Tuesday Runners"
    And I am watching "Watched Book Club"
    When I visit "/watch"
    And I pick the day 5 days from now in my neighborhood
    Then my neighborhood says "First Chapter with Watched Book Club"
    And my watch on "Watched Book Club" says "First Chapter"
    And "Watched Tuesday Runners" is not in my list
    When I pick the day 5 days from now in my neighborhood
    Then my watch on "Watched Tuesday Runners" says "Long Run"

  Scenario: Seeing which huddlz I'm going to
    Given an upcoming huddl "Long Run" exists in "Watched Tuesday Runners"
    And 3 more people have RSVPd to "Long Run"
    And I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    Then I should not see "You're going"
    When "wren.w@example.com" has RSVPd to "Long Run"
    Then my neighborhood says "You and 4 others are going."
    And my watch on "Watched Tuesday Runners" says "You're going"

  Scenario: A huddl published while I'm looking turns the lights on
    Given I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    Then my neighborhood says "It's quiet right now."
    When an upcoming huddl "Long Run" is published in "Watched Tuesday Runners"
    Then my neighborhood says "Next up: Long Run"

  Scenario: A group nearby plans something while I'm looking
    Given my home location is near "Watched Tuesday Runners"
    When I visit "/watch"
    Then my neighborhood says "Who are you curious about?"
    When an upcoming huddl "Long Run" is published in "Watched Tuesday Runners"
    Then my neighborhood says "Long Run"

  Scenario: Stopping from the list
    Given I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    And I click the "Stop watching" button
    Then I should see "You stopped watching Watched Tuesday Runners."
    And I am not watching any groups

  Scenario: Stopping from the group page
    Given I am watching "Watched Tuesday Runners"
    When I visit the group page for "Watched Tuesday Runners"
    And I click the "Stop watching" button
    And I visit "/watch"
    Then I am not watching any groups

  Scenario: Joining takes the group off the list until I leave it
    Given I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    And I click the "Join group" button
    Then I should see "You joined Watched Tuesday Runners."
    And I am not watching any groups
    And the join of "wren.w@example.com" to "Watched Tuesday Runners" is recorded as coming from "the Watch page"
    When "wren.w@example.com" leaves "Watched Tuesday Runners"
    And I visit "/watch"
    Then my watch on "Watched Tuesday Runners" says "Just starting out"

  Scenario: Members have no need to watch
    Given "wren.w@example.com" is a member of "Watched Tuesday Runners"
    When I visit the group page for "Watched Tuesday Runners"
    Then the "Watch" button should not be visible

  Scenario: Looking further than my city
    When I visit "/watch"
    And I click link "Browse groups"
    Then I should see "Browse groups" as the page heading
