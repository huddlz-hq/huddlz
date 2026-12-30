@async @database @conn @organizer_updates
Feature: Updates from the organizers
  As an organizer
  I want to tell the people going something that matters
  So that it reaches them without anyone chasing it elsewhere

  Background:
    Given the following users exist:
      | email             | display_name | role  |
      | olive@example.com | Olive Owner  | user  |
      | maya@example.com  | Maya Chen    | user  |
      | sam@example.com   | Sam Rivera   | user  |
      | quinn@example.com | Quinn Park   | user  |
      | staff@example.com | Staff Stella | admin |
    And a public group "Supper Club" exists with owner "olive@example.com"
    And an upcoming huddl "Winter supper" exists in "Supper Club"
    And "maya@example.com" and "sam@example.com" have RSVPd to "Winter supper"

  Scenario: Everyone going gets an update, and nobody else does
    Given "Winter supper" has room for 3 people
    And "quinn@example.com" is on the waitlist for "Winter supper"
    And "olive@example.com" has agreed to have their words checked
    And the check finds nothing wrong
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "The side door is open. Bring a warm layer."
    Then the update is sent to 2 people
    And the update "The side door is open. Bring a warm layer." is on the page
    And "maya@example.com" gets the update by email, on their phone and in their inbox
    And "sam@example.com" gets the update by email, on their phone and in their inbox
    But "quinn@example.com" doesn't get the update
    And "olive@example.com" doesn't get the update

  Scenario: Someone going reads the updates on the huddl's page
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And I am signed in as "maya@example.com"
    When I visit the huddl "Winter supper"
    Then the update "The side door is open." is on the page
    And I can't write an update

  Scenario: An update appears for someone who already has the page open
    Given I am signed in as "maya@example.com"
    And I visit the huddl "Winter supper"
    When "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    Then the update "The side door is open." is on the page

  Scenario: Someone who isn't going sees only how many there are, until they RSVP
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And I am signed in as "quinn@example.com"
    When I visit the huddl "Winter supper"
    Then I should see "1 update for people going"
    And I should see "RSVP to read it."
    And the update "The side door is open." is not on the page
    When I click the "RSVP to this huddl" button
    Then the update "The side door is open." is on the page
    When I click the "Cancel RSVP" button
    Then the update "The side door is open." is not on the page

  Scenario: A visitor sees only how many there are
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    When I visit the huddl "Winter supper"
    Then I should see "1 update for people going"
    And I should see "Sign in and RSVP to read it."
    And the update "The side door is open." is not on the page

  Scenario: Someone waiting for a spot sees only how many there are
    Given "Winter supper" has room for 3 people
    And "quinn@example.com" is on the waitlist for "Winter supper"
    And "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And I am signed in as "quinn@example.com"
    When I visit the huddl "Winter supper"
    Then I should see "1 update for people going"
    And I should see "You'll see it here if a spot opens up for you."
    And the update "The side door is open." is not on the page

  Scenario: Someone who was still waiting when the huddl ended isn't promised a spot
    Given "Winter supper" has room for 3 people
    And "quinn@example.com" is on the waitlist for "Winter supper"
    And "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And "Winter supper" ended yesterday
    And I am signed in as "quinn@example.com"
    When I visit the huddl "Winter supper"
    Then I should see "Only the organizers and people who RSVPd can read it."

  Scenario: An organizer agrees before their first update
    Given the check finds nothing wrong
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I click "Write an update"
    Then I'm told who reads my words and what they keep
    When I click the "Agree and continue" button
    And I send the update "The side door is open."
    Then the update "The side door is open." is on the page

  Scenario: Not agreeing sends nothing to anyone
    Given I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I click "Write an update"
    And I click the "Not now" button
    Then I can't write an update
    And nobody has been asked to check anything

  Scenario: Taking the agreement back stops it on a page that's already open
    Given "olive@example.com" has agreed to have their words checked
    And I am signed in as "olive@example.com"
    And I visit the huddl "Winter supper"
    When "olive@example.com" takes their agreement back in another session
    And I send the update "The side door is open."
    Then I'm told who reads my words and what they keep
    And nobody has been asked to check anything
    And no update has been sent

  Scenario: Words that could be read badly are the writer's to decide
    Given "olive@example.com" has agreed to have their words checked
    And the check says "I will destroy you all" could read as "a threat"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "I will destroy you all at Catan"
    Then I'm asked whether to send it as it is, because "I will destroy you all" could read as "a threat"
    And no update has been sent
    When I send it as it is
    Then the update "I will destroy you all at Catan" is on the page
    And "maya@example.com" gets the update by email, on their phone and in their inbox

  Scenario: Changing the words has them checked again
    Given "olive@example.com" has agreed to have their words checked
    And the check says "I will destroy you all" could read as "a threat"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "I will destroy you all at Catan"
    And I change the update to "Catan starts at eight"
    Then I'm no longer asked whether to send it as it is
    When the check finds nothing wrong
    And I send the update "Catan starts at eight"
    Then the update "Catan starts at eight" is on the page

  Scenario: Words that break a rule don't go out until they're changed
    Given "olive@example.com" has agreed to have their words checked
    And the check says "you absolute clown" breaks the rules as "harassment"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "Theo, you absolute clown"
    Then I'm told "you absolute clown" looks like "harassment", and to change the words
    And no update has been sent
    When the check finds nothing wrong
    And I send the update "Theo, you absolute clown "
    Then I'm told "you absolute clown" looks like "harassment", and to change the words
    And no update has been sent
    When I send the update "Theo, bring the dice"
    Then the update "Theo, bring the dice" is on the page

  Scenario: A threat is held and huddlz staff are told
    Given "olive@example.com" has agreed to have their words checked
    And the check says "I know where you park" is "a threat"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "Maya, I know where you park"
    Then I'm told "I know where you park" reads as "a threat", and that huddlz staff will look at it
    And no update has been sent
    And "staff@example.com" is told right away that words were held
    When I am signed in as "staff@example.com"
    And I visit "/admin/reports"
    Then I should see "Olive Owner"
    And I should see "Maya, I know where you park"
    And I should see "Held by the rules check"

  Scenario: The word about a held threat still opens it once someone else has handled it
    Given "olive@example.com" has agreed to have their words checked
    And the check says "I know where you park" is "a threat"
    And I am signed in as "olive@example.com"
    And I visit the huddl "Winter supper"
    And I send the update "Maya, I know where you park"
    And "staff@example.com" is told right away that words were held
    When another administrator has handled it
    And I am signed in as "staff@example.com"
    And I open the notification in my inbox
    Then I should see "Maya, I know where you park"

  Scenario: A held threat doesn't go out on a second try
    Given "olive@example.com" has agreed to have their words checked
    And the check says "I know where you park" is "a threat"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "Maya, I know where you park"
    And the check finds nothing wrong
    And I send the update "Maya, I know where you park"
    Then no update has been sent
    And staff have 1 thing to look at

  Scenario: An update goes out even when its writer closes the page while it's being read
    Given "olive@example.com" has agreed to have their words checked
    And the check finds nothing wrong
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "The side door is open." and close the page while it's being read
    Then "maya@example.com" gets the update by email, on their phone and in their inbox

  Scenario: A threat is held even when its writer closes the page while it's being read
    Given "olive@example.com" has agreed to have their words checked
    And the check says "I know where you park" is "a threat"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "Maya, I know where you park" and close the page while it's being read
    Then no update has been sent
    And staff have 1 thing to look at

  Scenario: The words stay put when the check can't be reached
    Given "olive@example.com" has agreed to have their words checked
    And the check can't be reached
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update "The side door is open."
    Then I'm told it couldn't be checked and to try again
    And no update has been sent
    When the check finds nothing wrong
    And I send it again
    Then the update "The side door is open." is on the page

  Scenario: An empty update goes nowhere
    Given "olive@example.com" has agreed to have their words checked
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I send the update " "
    Then I should see "Write something first."
    And nobody has been asked to check anything

  Scenario: Organizers can post before anyone RSVPs
    Given an upcoming huddl "Spring supper" exists in "Supper Club"
    And "olive@example.com" has agreed to have their words checked
    And the check finds nothing wrong
    And I am signed in as "olive@example.com"
    When I visit the huddl "Spring supper"
    Then I should see "Nobody else is going yet. Anyone who RSVPs can read it here."
    When I send the update "Parking is behind the hall."
    Then the update "Parking is behind the hall." is on the page

  Scenario: An organizer removes an update
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I remove the update "The side door is open."
    Then the update "The side door is open." is not on the page
    And "maya@example.com" can no longer read it from their inbox

  Scenario: The updates of an archived group stay as they are
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And "Winter supper" ended yesterday
    And "Supper Club" has been archived
    And I am signed in as "olive@example.com"
    When I open the archived huddl "Winter supper"
    Then the update "The side door is open." is on the page
    But I can't remove an update

  Scenario: An update that's removed before its email goes out is never emailed
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    When "olive@example.com" removes the update "The side door is open."
    Then "maya@example.com" doesn't get the update

  Scenario: Someone who gives up their spot before the email goes out doesn't get it
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    When "maya@example.com" cancels their RSVP to "Winter supper"
    Then "maya@example.com" doesn't get the update

  Scenario: An update doesn't arrive after word that the huddl was cancelled
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    When "Winter supper" has been cancelled
    Then "maya@example.com" hears of the cancellation, and nothing about the update

  Scenario: An organizer who gives up their spot isn't told either, though they can read it
    Given "maya@example.com" is an organizer of "Supper Club"
    And "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    When "maya@example.com" cancels their RSVP to "Winter supper"
    Then "maya@example.com" gets nothing about it by email or on their phone
    But "maya@example.com" finds the update in their inbox

  Scenario: Someone who turned these emails off still finds the update in their inbox
    Given "maya@example.com" doesn't want emails about updates
    When "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    Then "maya@example.com" gets no email about it
    But "maya@example.com" finds the update in their inbox

  Scenario Outline: Updates belong to huddlz people are going to
    Given "olive@example.com" has agreed to have their words checked
    And "Winter supper" <state>
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    Then I can't write an update
    And "olive@example.com" can't send an update about "Winter supper"
    And nobody has been asked to check anything

    Examples:
      | state                       |
      | has been cancelled          |
      | ended more than a week ago  |

  Scenario: Organizers can still thank people after a huddl
    Given "olive@example.com" has agreed to have their words checked
    And the check finds nothing wrong
    And "Winter supper" ended yesterday
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    Then I should see "2 people who RSVPd get it here, and by email or phone if they have those on."
    When I send the update "Thank you all for coming!"
    Then the update "Thank you all for coming!" is on the page
    And "maya@example.com" gets the update by email, on their phone and in their inbox
    When I am signed in as "quinn@example.com"
    And I visit the huddl "Winter supper"
    Then I should see "1 update for people who RSVPd"
    And I should see "Only the organizers and people who RSVPd can read it."

  Scenario: An organizer sees that one person gets it
    Given "olive@example.com" has agreed to have their words checked
    And "sam@example.com" cancels their RSVP to "Winter supper"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    Then I should see "1 person going gets it here, and by email or phone if they have those on. The waitlist doesn't."

  Scenario: An update opens from the inbox after its group has moved
    Given "olive@example.com" has sent the update "The side door is open." about "Winter supper"
    And "Supper Club" has moved to "supper-society"
    And I am signed in as "maya@example.com"
    When I open the notification in my inbox
    Then the update "The side door is open." is on the page
    And the email to "maya@example.com" links to the huddl under "supper-society"

  Scenario: Someone who's been suspended isn't counted among the people who get it
    Given "olive@example.com" has agreed to have their words checked
    And "Winter supper" ended yesterday
    And "sam@example.com" has been suspended
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    Then I should see "1 person who RSVPd gets it here, and by email or phone if they have those on."

  Scenario: Only organizers can send updates
    Given "maya@example.com" has agreed to have their words checked
    Then "maya@example.com" can't send an update about "Winter supper"
    And nobody has been asked to check anything

  Scenario: An organizer sends an update from the app
    Given the check says "I will destroy you all" could read as "a threat"
    When "olive@example.com" sends "I will destroy you all at Catan" about "Winter supper" from the app
    Then the app says they need to agree first
    When "olive@example.com" agrees to the check from the app
    And "olive@example.com" sends "I will destroy you all at Catan" about "Winter supper" from the app
    Then the app says "I will destroy you all" could read as "a threat"
    When the check says "I will destroy you all" breaks the rules as "a threat"
    And "olive@example.com" tries to send it as it is from the app
    Then the app says it breaks the rules as "a threat"
    When the check says "I will destroy you all" could read as "a threat"
    And "olive@example.com" sends it as it is from the app
    Then "maya@example.com" reads "I will destroy you all at Catan" from "Olive Owner" in the app
    But "quinn@example.com" reads only that there is 1 update in the app
