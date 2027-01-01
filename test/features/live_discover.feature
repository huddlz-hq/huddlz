@async @database @conn @live_discover
Feature: Discover keeps up while it is open
  As someone looking for something to do
  I want what I see to be true without the page moving under me
  So that I can take my time and still not miss anything

  Background:
    Given the following users exist:
      | email                        | role | display_name |
      | owner-discover@example.com   | user | Owner Olive  |
      | member-discover@example.com  | user | Member Maya  |
    And a public group "Open Air Club" exists with owner "owner-discover@example.com"
    And "member-discover@example.com" is a member of "Open Air Club"

  Scenario: The huddlz I am looking at follow what happens to them
    Given the owner publishes "Sunrise hike" in "Open Air Club"
    And I visit "/discover"
    When "member-discover@example.com" RSVPs to "Sunrise hike" in another session
    Then the page I have open says "2 RSVPs"
    When the owner renames "Sunrise hike" to "Sunset hike"
    Then the page I have open says "Sunset hike"
    When the owner cancels "Sunset hike"
    Then the page I have open no longer lists "Sunset hike"

  Scenario: New huddlz wait until I ask for them
    Given the owner publishes "Sunrise hike" in "Open Air Club"
    And I visit "/discover"
    When the owner publishes "Moonlight walk" in "Open Air Club"
    Then the page I have open says "Show 1 new huddl"
    And I should not see "Moonlight walk"
    When the owner publishes "Kite day" in "Open Air Club"
    Then the page I have open says "Show 2 new huddlz"
    When I ask for the new huddlz
    Then I should see "Moonlight walk"
    And I should see "Kite day"
    And the page I have open no longer lists "Show 2 new huddlz"

  Scenario: The later dates of a new series count once they are ready
    Given the owner publishes "Sunrise hike" in "Open Air Club"
    And I visit "/discover"
    When the owner publishes "Monday stroll" in "Open Air Club" for 3 weeks
    Then the page I have open says "Show 1 new huddl"
    When the later dates of the series are ready
    Then the page I have open says "Show 3 new huddlz"

  Scenario: The offer goes when the new huddl does
    Given a public group "Hill Club" exists with owner "owner-discover@example.com"
    And the owner publishes "Sunrise hike" in "Open Air Club"
    And I visit "/discover"
    When the owner publishes "Moonlight walk" in "Hill Club"
    And the owner publishes "Kite day" in "Hill Club"
    Then the page I have open says "Show 2 new huddlz"
    When the owner cancels "Kite day"
    Then the page I have open says "Show 1 new huddl"
    When the owner makes "Hill Club" private
    Then the page I have open no longer lists "new huddl"

  Scenario: The first huddl appears by itself where there was nothing to read
    Given I visit "/discover"
    And I should see "Nothing coming up"
    When the owner publishes "Sunrise hike" in "Open Air Club"
    Then the page I have open says "Sunrise hike"

  Scenario: New huddlz I could not open are not mentioned
    Given a private group "Quiet Circle" exists with owner "owner-discover@example.com"
    And the owner publishes "Sunrise hike" in "Open Air Club"
    And I visit "/discover"
    When the owner publishes "Secret supper" in "Quiet Circle"
    And the owner renames "Sunrise hike" to "Sunset hike"
    Then the page I have open says "Sunset hike"
    And I should not see "new huddl"

  Scenario: A huddl leaves the list when it ends
    Given the owner publishes "Kite day" in "Open Air Club"
    And "Sunrise hike" in "Open Air Club" is about to end
    When I visit "/discover"
    Then I should see "Sunrise hike"
    And soon the page I have open no longer lists "Sunrise hike"
    And I should see "Kite day"

  Scenario: The groups I am looking at follow what happens to them
    Given I visit "/discover?scope=groups"
    When someone joins "Open Air Club"
    Then the page I have open says "3 members"
    When the owner makes "Open Air Club" private
    Then the page I have open no longer lists "Open Air Club"
