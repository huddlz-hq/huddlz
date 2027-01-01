@async @database @conn
Feature: Earning stickers
  As someone who likes getting out there
  I want stickers for the huddlz, groups and years behind me
  So that I can enjoy how far I've come and see what's next

  Background:
    Given the following users exist:
      | email                 | display_name |
      | owner.s@example.com   | Owner Odette |
      | sam.s@example.com     | Sam Sticker  |
    And a public group "Sticker Tuesday Runners" exists with owner "owner.s@example.com"
    And I am signed in as "sam.s@example.com"

  Scenario: Someone new starts with one and sees what comes next
    When I click "Stickers" in the sidebar
    Then I should see "Stickers" as the page heading
    And the sidebar marks "Stickers" as the current page
    And I have the sticker for joining this year
    And the sticker "Left the house" is next, at "0 of 1 huddl"
    And the sticker "One of us" is next, at "0 of 1 group"
    And I should see "You find out when you get one"

  Scenario: A huddl counts once it's over
    Given I RSVPd to 9 huddlz of "Sticker Tuesday Runners" that are over
    And I RSVPd to a huddl of "Sticker Tuesday Runners" that is still to come
    When I visit "/stickers"
    Then I have the sticker "Left the house"
    And I have the sticker "Has plans"
    And the sticker "Touched grass" is next, at "9 of 10 huddlz"
    When that huddl is over
    And I visit "/stickers"
    Then I have the sticker "Touched grass"
    And the sticker "Social butterfly" is next, at "10 of 25 huddlz"

  Scenario: Cancelled huddlz and waitlists don't count
    Given I RSVPd to a huddl of "Sticker Tuesday Runners" that was cancelled
    And I was on the waitlist of a huddl of "Sticker Tuesday Runners" that is over
    When I visit "/stickers"
    Then the sticker "Left the house" is next, at "0 of 1 huddl"

  Scenario: Every year is another lap, however many there are
    Given I joined huddlz 12 years ago
    When I visit "/stickers"
    Then I have the sticker "One lap"
    And I have the sticker "12 laps"
    And the sticker "13 laps" is next

  Scenario: Leaving a group doesn't take a sticker back
    Given "sam.s@example.com" is a member of "Sticker Tuesday Runners"
    When I visit "/stickers"
    Then I have the sticker "One of us"
    When "sam.s@example.com" leaves "Sticker Tuesday Runners"
    And I visit "/stickers"
    Then I have the sticker "One of us"

  Scenario: Organizers have stickers of their own
    Given I organize a group that has held 10 huddlz
    When I visit "/stickers"
    Then I have the sticker "Started something"
    And I have the sticker "Ordered the pizza"
    And I have the sticker "Herds cats"
    And the sticker "Has the keys" is next, at "10 of 25 organized"

  Scenario: Surprises stay secret until they're earned
    When I visit "/stickers"
    Then I should not see "Double feature"
    Given I RSVPd to 2 huddlz of "Sticker Tuesday Runners" on the same day
    When I visit "/stickers"
    Then I have the sticker "Double feature"

  Scenario: The bell tells me once, and no email goes out
    Given I RSVPd to 1 huddlz of "Sticker Tuesday Runners" that are over
    When the day's stickers are handed out
    And the day's stickers are handed out
    Then no sticker email is on its way
    When I visit "/notifications"
    Then I should see "Inbox 1 unread"
    And I should see "3 new stickers"
    And I should see "Left the house"
    When I open the notification "3 new stickers"
    Then I should see "Stickers" as the page heading
