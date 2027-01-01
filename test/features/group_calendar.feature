@async @database @conn
Feature: A group's month at a glance
  As someone who follows a group
  I want to see its huddlz laid out on a calendar
  So that I can tell what is on each day without reading a list

  Background:
    Given the following users exist:
      | email                      | display_name | role    |
      | owner+calendar@example.com | Olive Owner  | regular |
      | hiker+calendar@example.com | Hana Hiker   | regular |
    And "Desert Hikers" is a public group run by "owner+calendar@example.com"

  Scenario: A visitor sees a month of the group's huddlz
    Given "Desert Hikers" has scheduled "Sunrise walk" on day 5 of next month
    And "Desert Hikers" has scheduled "Night hike" on day 20 of next month
    And another group has scheduled "Chess night" on day 5 of next month
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    Then the calendar has "Sunrise walk" on day 5
    And the calendar has "Night hike" on day 20
    And the calendar counts 2 huddlz in the month
    And the calendar does not have "Chess night"

  Scenario: Opening a day lists what is on and closing it goes back to the month
    Given "Desert Hikers" has scheduled "Sunrise walk" on day 5 of next month
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    And I open day 5 of the calendar
    Then the open day lists "Sunrise walk"
    When I close the open day
    Then the calendar has "Sunrise walk" on day 5

  Scenario: Earlier huddlz stay on the calendar
    Given "Desert Hikers" held "Autumn walk" last month
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to last month
    Then the calendar says "Autumn walk" is "Completed"

  Scenario: The calendar says which huddlz I am going to
    Given "Desert Hikers" has scheduled "Sunrise walk" on day 5 of next month
    And "Desert Hikers" has scheduled "Night hike" on day 20 of next month
    And I am signed in as "hiker+calendar@example.com"
    And I am going to "Sunrise walk"
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    Then the calendar says "Sunrise walk" is "Going"
    And the calendar says "Night hike" is "Upcoming"

  Scenario: Only members see members-only huddlz on the calendar
    Given "Desert Hikers" has scheduled the members-only "Planning night" on day 12 of next month
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    Then the calendar does not have "Planning night"
    Given I am signed in as "hiker+calendar@example.com"
    And I have joined "Desert Hikers"
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    Then the calendar has "Planning night" on day 12

  Scenario: Drafts and cancelled huddlz stay off the calendar
    Given "Desert Hikers" has drafted "Maybe a picnic" on day 7 of next month
    And "Desert Hikers" has cancelled "Rained out" on day 8 of next month
    And I am signed in as "owner+calendar@example.com"
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    Then the calendar does not have "Maybe a picnic"
    And the calendar does not have "Rained out"

  Scenario: A late huddl is on the day it happens where it happens
    Given "Desert Hikers" has scheduled "Stargazing" at 10:30 PM in Phoenix on day 15 of next month
    When I open the calendar from New York on the "Desert Hikers" page
    And I move the calendar to next month
    Then the calendar has "Stargazing" on day 15
    When I open day 15 of the calendar
    Then the open day says "Stargazing" starts on the day after on my clock

  Scenario: A huddl isn't over because its day is over where I am
    Given "Desert Hikers" has scheduled "Beach walk" in Pago Pago an hour from now
    And I am signed in as "hiker+calendar@example.com"
    And I am going to "Beach walk"
    When I look for "Beach walk" on the calendar from Kiritimati, where it is a day later
    Then the calendar says "Beach walk" is "Going"

  Scenario: A huddl I went to yesterday is over, though it was already today there
    Given "Desert Hikers" held "Temple walk" in Tokyo when it was 5:00 PM yesterday in Phoenix
    And I am signed in as "hiker+calendar@example.com"
    And I went to "Temple walk"
    When I look for "Temple walk" on the calendar from Phoenix
    Then the calendar says "Temple walk" is "Attended"

  Scenario: An archived group has its history and no calendar
    Given "Desert Hikers" held "Autumn walk" last month
    And I am signed in as "hiker+calendar@example.com"
    And I have joined "Desert Hikers"
    And "Desert Hikers" has been archived
    When I open the "Desert Hikers" page at the address of its calendar
    Then I see "Autumn walk" in its history
    And the page offers no calendar

  Scenario: An open calendar follows the group
    Given "Desert Hikers" has scheduled "Sunrise walk" on day 5 of next month
    When I open the calendar on the "Desert Hikers" page
    And I move the calendar to next month
    And I open day 5 of the calendar
    And "Desert Hikers" has scheduled "Moonlight walk" on day 5 of next month
    Then the page I have open says "Moonlight walk"
    When the owner renames the group "Desert Hikers" to "Desert Walkers"
    Then the page I have open says "Desert Walkers"
    And the open day lists "Moonlight walk"
