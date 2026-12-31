@async @database @conn @huddl_chat
Feature: The chat on a huddl's page
  As someone interested in a huddl
  I want to ask and answer where everyone can see it
  So that people help each other and organizers don't have to do it all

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
    And "maya@example.com" has RSVPd to "Winter supper"

  Scenario: Someone who isn't going asks, and someone who is answers
    Given "sam@example.com" has agreed to have their words checked
    And the check finds nothing wrong
    And "maya@example.com" has written "Bringing soup!" in the chat of "Winter supper"
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    And I send the message "Is there step-free access?"
    And "maya@example.com" has written "Yes, the side door has a ramp." in the chat of "Winter supper"
    Then the chat reads, from first to last:
      | Bringing soup!                 |
      | Is there step-free access?     |
      | Yes, the side door has a ramp. |

  Scenario: A members-only huddl's chat is for the group's members
    Given "sam@example.com" is a member of "Supper Club"
    And "Winter supper" becomes members-only
    And "sam@example.com" has written "Is there parking?" in the chat of "Winter supper"
    Then "olive@example.com" has 1 unread notification about the chat
    When I am signed in as "sam@example.com"
    And I visit the huddl "Winter supper"
    Then the message "Is there parking?" is in the chat
    But "quinn@example.com" can't read or write in the chat of "Winter supper"

  Scenario: It shows which messages come from an organizer
    Given "olive@example.com" has written "Doors open at six." in the chat of "Winter supper"
    And "maya@example.com" has written "Bringing soup!" in the chat of "Winter supper"
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    Then the message "Doors open at six." is marked as an organizer's
    But the message "Bringing soup!" is not marked as an organizer's

  Scenario: A visitor sees how many messages there are, and signs in to read them
    Given "maya@example.com" has written "Bringing soup!" in the chat of "Winter supper"
    When I visit the huddl "Winter supper"
    Then I should see "1 message"
    And I should see "Sign in to read and reply"
    And the message "Bringing soup!" is not in the chat

  Scenario: Someone agrees before their first message
    Given the check finds nothing wrong
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    And I click "Write a message"
    Then I'm told who reads my words and what they keep
    When I click the "Agree and continue" button
    And I send the message "Is there parking?"
    Then the message "Is there parking?" is in the chat

  Scenario: Someone who hasn't confirmed their address reads, but doesn't write
    Given "maya@example.com" has written "Bringing soup!" in the chat of "Winter supper"
    And "sam@example.com" hasn't confirmed their address
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    Then the message "Bringing soup!" is in the chat
    But I can't write in the chat
    And I should see "Confirm your email before you write in the chat."

  Scenario: Words that break a rule don't go out
    Given "sam@example.com" has agreed to have their words checked
    And the check says "you absolute clown" breaks the rules as "harassment"
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    And I send the message "Theo, you absolute clown"
    Then I'm told "you absolute clown" looks like "harassment", and to change the words
    And nothing has been written in the chat
    When the check finds nothing wrong
    And I send the message "Theo, bring the dice"
    Then the message "Theo, bring the dice" is in the chat

  Scenario: Words that could be read badly are the writer's to decide
    Given "sam@example.com" has agreed to have their words checked
    And the check says "I will destroy you all" could read as "a threat"
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    And I send the message "I will destroy you all at Catan"
    Then I'm asked whether to send it as it is, because "I will destroy you all" could read as "a threat"
    And nothing has been written in the chat
    When I send the message as it is
    Then the message "I will destroy you all at Catan" is in the chat

  Scenario: People take back what they wrote
    Given "sam@example.com" has written "I can't make it" in the chat of "Winter supper"
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    And I delete my message "I can't make it"
    Then the message "I can't make it" is not in the chat

  Scenario: An organizer removes someone's message
    Given "sam@example.com" has written "Buy my old sofa" in the chat of "Winter supper"
    And I am signed in as "olive@example.com"
    When I visit the huddl "Winter supper"
    And I remove the message "Buy my old sofa"
    Then the message "Buy my old sofa" is not in the chat

  Scenario: Someone reports a message, and the organizers look at it
    Given "sam@example.com" has written "Buy my old sofa" in the chat of "Winter supper"
    And I am signed in as "maya@example.com"
    When I visit the huddl "Winter supper"
    And I report the message "Buy my old sofa"
    Then the message "Buy my old sofa" is not in the chat
    And I should see "You reported this message, so it's hidden for you."
    And "olive@example.com" is told by email and in their inbox that a message was reported
    But "sam@example.com" isn't told that a message was reported
    When I am signed in as "olive@example.com"
    And I visit the huddl "Winter supper"
    Then the message "Buy my old sofa" is marked as reported
    When I am signed in as "quinn@example.com"
    And I visit the huddl "Winter supper"
    Then the message "Buy my old sofa" is not marked as reported

  Scenario: A report about an organizer goes to huddlz staff, with their words
    Given "olive@example.com" has written "Maya can't cook" in the chat of "Winter supper"
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    And I report the organizer's message "Maya can't cook"
    Then "sam@example.com" has an open report about "olive@example.com" for "other" saying "Maya can't cook"
    And "olive@example.com" isn't told that a message was reported

  Scenario: Organizers and people who've written hear about new messages once, until they look
    Given "sam@example.com" has written "Is there parking?" in the chat of "Winter supper"
    Then "olive@example.com" has 1 unread notification about the chat
    But "sam@example.com" has 0 unread notifications about the chat
    When "quinn@example.com" has written "Behind the hall." in the chat of "Winter supper"
    Then "olive@example.com" has 1 unread notification about the chat
    And "sam@example.com" has 1 unread notification about the chat
    But "maya@example.com" has 0 unread notifications about the chat
    And nobody gets an email about the chat
    When I am signed in as "olive@example.com"
    And I visit the huddl "Winter supper"
    And I look at the page
    Then "olive@example.com" has 0 unread notifications about the chat
    When "quinn@example.com" has written "It's free after five." in the chat of "Winter supper"
    Then "sam@example.com" has 1 unread notification about the chat

  Scenario: What arrives while someone is looking at the chat isn't news to them
    Given I am signed in as "olive@example.com"
    And I visit the huddl "Winter supper"
    And I look at the page
    When "sam@example.com" has written "Is there parking?" in the chat of "Winter supper"
    Then the message "Is there parking?" is in the chat
    And "olive@example.com" has 0 unread notifications about the chat
    When I look away from the page
    And "sam@example.com" has written "Found it!" in the chat of "Winter supper"
    Then the message "Found it!" is in the chat
    And "olive@example.com" has 1 unread notification about the chat
    When I look at the page
    Then "olive@example.com" has 0 unread notifications about the chat

  Scenario: A long chat starts at its latest messages
    Given 60 messages have been written in the chat of "Winter supper"
    And I am signed in as "maya@example.com"
    When I visit the huddl "Winter supper"
    Then the message "Message 60" is in the chat
    But the message "Message 10" is not in the chat
    When I click "Show earlier messages"
    Then the message "Message 10" is in the chat

  Scenario Outline: The chat closes, and what was written stays
    Given "sam@example.com" has agreed to have their words checked
    And "maya@example.com" has written "Bringing soup!" in the chat of "Winter supper"
    And "Winter supper" <state>
    And I am signed in as "sam@example.com"
    When I visit the huddl "Winter supper"
    Then the message "Bringing soup!" is in the chat
    But I can't write in the chat

    Examples:
      | state                      |
      | has been cancelled         |
      | ended more than a week ago |

  Scenario: People can still talk after a huddl
    Given "maya@example.com" has agreed to have their words checked
    And the check finds nothing wrong
    And "Winter supper" ended yesterday
    And I am signed in as "maya@example.com"
    When I visit the huddl "Winter supper"
    And I send the message "Who left a blue scarf?"
    Then the message "Who left a blue scarf?" is in the chat
