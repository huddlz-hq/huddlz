@async @database @conn @whos_going
Feature: Who's going
  As someone going to a huddl
  I want to see who else is going
  So that I know who to expect, while nobody else can see that I'm going

  Background:
    Given the following users exist:
      | email               | display_name |
      | owner14@example.com | Owner Olive  |
      | maya14@example.com  | Maya Chen    |
      | sam14@example.com   | Sam Rivera   |
      | quinn14@example.com | Quinn Park   |
    And a public group "Going Portland Elixir" exists with owner "owner14@example.com"
    And an upcoming huddl "Elixir hack night" exists in "Going Portland Elixir"
    And "maya14@example.com" and "sam14@example.com" have RSVPd to "Elixir hack night"

  Scenario: Someone going sees who else is going
    Given I am signed in as "maya14@example.com"
    When I visit the huddl "Elixir hack night"
    Then the people going are "You, Owner Olive, Sam Rivera"

  Scenario: Someone who has not RSVPd sees only the count
    Given I am signed in as "quinn14@example.com"
    When I visit the huddl "Elixir hack night"
    Then I should see "3 people attending"
    And nobody going is named
    And I should see "RSVP to see who's going."

  Scenario: A visitor sees only the count
    When I visit the huddl "Elixir hack night"
    Then I should see "3 people attending"
    And nobody going is named
    And I should see "Sign in and RSVP to see who's going."

  Scenario: The group's owner gets no exception on the huddl page
    Given "owner14@example.com" cancels their RSVP to "Elixir hack night"
    And I am signed in as "owner14@example.com"
    When I visit the huddl "Elixir hack night"
    Then nobody going is named
    And I should see "RSVP to see who's going."

  Scenario: RSVPing reveals the list and cancelling hides it
    Given I am signed in as "quinn14@example.com"
    When I visit the huddl "Elixir hack night"
    And I click the "RSVP to this huddl" button
    Then the people going are "You, Owner Olive, Maya Chen, Sam Rivera"
    When I click the "Cancel RSVP" button
    Then nobody going is named

  Scenario: Someone on the waitlist sees who's going
    Given "Elixir hack night" has room for 3 people
    And I am signed in as "quinn14@example.com"
    When I visit the huddl "Elixir hack night"
    Then I should see "Join the waitlist to see who's going."
    When I click the "Join waitlist" button
    Then the people going are "Owner Olive, Maya Chen, Sam Rivera"

  Scenario: Someone else RSVPing appears without a reload
    Given I am signed in as "maya14@example.com"
    And I visit the huddl "Elixir hack night"
    When "quinn14@example.com" RSVPs to "Elixir hack night" in another session
    Then the people going are "You, Owner Olive, Sam Rivera, Quinn Park"

  Scenario: Someone else cancelling their RSVP disappears without a reload
    Given I am signed in as "maya14@example.com"
    And I visit the huddl "Elixir hack night"
    When "sam14@example.com" cancels their RSVP to "Elixir hack night"
    Then the people going are "You, Owner Olive"

  Scenario: A long list folds to six names
    Given 10 more people have RSVPd to "Elixir hack night"
    And I am signed in as "maya14@example.com"
    When I visit the huddl "Elixir hack night"
    Then 6 people going are named
    When I click the "Show all 13" button
    Then 13 people going are named
    And I should see "Show fewer"
    When "quinn14@example.com" RSVPs to "Elixir hack night" in another session
    Then 14 people going are named
    When I click the "Show fewer" button
    Then 6 people going are named
    When I click the "Show all 14" button
    Then 14 people going are named

  Scenario: Nobody has RSVPd yet
    Given an upcoming huddl "Lightning talks" exists in "Going Portland Elixir"
    And "owner14@example.com" cancels their RSVP to "Lightning talks"
    And I am signed in as "quinn14@example.com"
    When I visit the huddl "Lightning talks"
    Then I should see "No one yet."
    And I should not see "RSVP to see who's going."

  Scenario: An ended huddl shows who RSVPd, not who came
    Given a past huddl "Elixir retro" exists in "Going Portland Elixir"
    And "maya14@example.com" and "sam14@example.com" have RSVPd to "Elixir retro"
    And I am signed in as "maya14@example.com"
    When I visit the huddl "Elixir retro"
    Then I should see "2 people RSVPd"
    And I should not see "attended"
    And the people going are "You, Sam Rivera"

  Scenario: A visitor cannot RSVP to reveal an ended huddl's list
    Given a past huddl "Elixir retro" exists in "Going Portland Elixir"
    And "maya14@example.com" and "sam14@example.com" have RSVPd to "Elixir retro"
    When I visit the huddl "Elixir retro"
    Then nobody going is named
    And I should see "Only people who RSVPd can see this list."
    And I should not see "Sign in and RSVP to see who's going."

  Scenario: An organizer who is not going hears about an RSVP without the name
    Given "owner14@example.com" cancels their RSVP to "Elixir hack night"
    When "quinn14@example.com" RSVPs to "Elixir hack night" in another session
    Then "owner14@example.com" is told someone RSVPd to "Elixir hack night", now with 3 people going
    And nothing sent to "owner14@example.com" names "Quinn Park"

  Scenario: An organizer who is not going hears about a cancelled RSVP without the name
    Given "owner14@example.com" cancels their RSVP to "Elixir hack night"
    When "sam14@example.com" cancels their RSVP to "Elixir hack night"
    Then "owner14@example.com" is told someone cancelled their RSVP to "Elixir hack night", now with 1 person going
    And nothing sent to "owner14@example.com" names "Sam Rivera"

  Scenario: An organizer who is going hears who RSVPd and who cancelled
    When "quinn14@example.com" RSVPs to "Elixir hack night" in another session
    And "sam14@example.com" cancels their RSVP to "Elixir hack night"
    Then "owner14@example.com" is told "Quinn Park RSVPd to Elixir hack night"
    And "owner14@example.com" is told "Sam Rivera cancelled their RSVP to Elixir hack night"

  Scenario: An organizer who gives up their spot stops hearing names
    Given "quinn14@example.com" RSVPs to "Elixir hack night" in another session
    When "owner14@example.com" cancels their RSVP to "Elixir hack night"
    Then "owner14@example.com" is told someone RSVPd to "Elixir hack night", now with 3 people going
    And nothing sent to "owner14@example.com" names "Quinn Park"

  Scenario: An organizer who is not going hears about a members-only huddl without names
    Given "maya14@example.com" is a member of "Going Portland Elixir"
    And "sam14@example.com" is a member of "Going Portland Elixir"
    And "Elixir hack night" becomes members-only
    And "owner14@example.com" cancels their RSVP to "Elixir hack night"
    When "maya14@example.com" cancels their RSVP to "Elixir hack night"
    Then "owner14@example.com" is told someone cancelled their RSVP to "Elixir hack night", now with 1 person going
    When "maya14@example.com" RSVPs to "Elixir hack night" in another session
    Then "owner14@example.com" is told someone RSVPd to "Elixir hack night", now with 2 people going
    And nothing sent to "owner14@example.com" names "Maya Chen"

  Scenario: An organizer who leaves the group stops seeing names in old news
    Given "maya14@example.com" is a member of "Going Portland Elixir"
    And "quinn14@example.com" is an organizer of "Going Portland Elixir"
    And "Elixir hack night" becomes members-only
    And "quinn14@example.com" RSVPs to "Elixir hack night" in another session
    When "maya14@example.com" cancels their RSVP to "Elixir hack night"
    Then the inbox of "quinn14@example.com" names "Maya Chen"
    When "Elixir hack night" is over
    And "quinn14@example.com" leaves "Going Portland Elixir"
    Then the inbox of "quinn14@example.com" no longer names "Maya Chen"

  Scenario Outline: The API names people going only to people who are going
    When "maya14@example.com" reads who is going to "Elixir hack night" through "<api>"
    Then the API names "Sam Rivera" among the people going
    When "quinn14@example.com" reads who is going to "Elixir hack night" through "<api>"
    Then the API names nobody

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: A spot kept from before a privacy edit does not grant access to the attendee list
    Given "Elixir hack night" becomes members-only
    And "maya14@example.com" still holds a spot on "Elixir hack night"
    When "owner14@example.com" reads who is going to "Elixir hack night" through "<api>"
    Then the API names "Maya Chen" among the people going
    When "maya14@example.com" reads who is going to "Elixir hack night" through "<api>"
    Then the API names nobody

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
