@huddl_chat_browser
Feature: The chat on a huddl's page, in a browser
  Scenario: The news leads to the chat, and a sent message leaves the box
    Given someone wrote in my huddl's chat while I was away
    When I open the news about it in my browser
    Then the chat is in view
    And the bell has no news
    When I send an answer
    Then the answer is in the chat
    And the box for my message is empty

  Scenario: The news of a report leads to the message, and to the chat once it's gone
    Given someone reported a message in my huddl's chat
    When I open the news of the report in my browser
    Then the reported message is in view
    When someone has removed the message
    And I open the news of the report in my browser
    Then the chat is in view

  Scenario: What arrives while I'm in another tab is still news to me
    Given I have my huddl open in a tab I'm not looking at
    When someone writes in its chat
    Then the bell says I have news
    When my browser loses its connection
    And my browser reconnects
    Then the bell says I have news
    When I look at the tab again
    Then the bell has no news
